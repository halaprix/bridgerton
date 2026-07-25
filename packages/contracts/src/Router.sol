// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IRouter} from "./interfaces/IRouter.sol";
import {IMessageAdapter} from "./interfaces/IMessageAdapter.sol";
import {IBridgertonReceiver} from "./interfaces/IBridgertonReceiver.sol";
import {MessageLib, MessageStatus} from "./libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";

/// @title Router
/// @notice Core router contract for sending cross-chain messages in the Bridgerton framework.
/// @dev Manages adapter authorization, message nonce assignment, delivery quorum accounting,
/// keeper set administration, and outbound message dispatching.
contract Router is IRouter, Ownable {
    /// @notice Maximum number of adapters a single quorum send may fan out through.
    uint8 public constant MAX_ADAPTERS = 8;

    /// @notice Canonical chain ID of the local network domain.
    uint64 public immutable localChainId;

    /// @notice Ordered list of keeper addresses authorized to co-sign execution receipts.
    address[] public keepers;

    /// @notice Mapping tracking keeper membership for O(1) signature checks.
    mapping(address => bool) public isKeeper;

    /// @notice Number of distinct keeper signatures required to acknowledge a receipt.
    uint8 public ackThreshold;

    /// @notice Minimum delivery quorum this router accepts for inbound messages (owner-set floor).
    uint8 public minQuorum;

    /// @notice Monotonically incrementing global message sequence nonce.
    uint64 public nonce;

    /// @notice Mapping tracking message status by message ID.
    mapping(bytes32 => MessageStatus) internal _status;

    /// @notice Mapping tracking execution receipts by message ID.
    mapping(bytes32 => MessageLib.Receipt) internal _receipts;

    /// @notice Mapping tracking authorized message adapters.
    mapping(address => bool) public allowedAdapters;

    /// @notice Mapping tracking the number of distinct adapter deliveries per message ID.
    mapping(bytes32 => uint8) internal _deliveryCount;

    /// @notice Mapping tracking which adapters have already delivered a given message ID.
    mapping(bytes32 => mapping(address => bool)) public hasDelivered;

    /// @notice Thrown when an unauthorized adapter address is used to send a message.
    error AdapterNotAllowed();

    /// @notice Thrown when a message delivery is attempted by an adapter that already delivered this message ID.
    error AlreadyDelivered();

    /// @notice Thrown when attempting an action on a message with an invalid status.
    error InvalidStatus();

    /// @notice Thrown when a recovered acknowledgment signer is not a keeper or signatures are not in
    /// strictly ascending signer order.
    error InvalidMultiSigKeeper();

    /// @notice Thrown when the number of acknowledgment signatures does not equal the ack threshold.
    error InvalidSignatureCount();

    /// @notice Thrown when a keeper set update has invalid members or an out-of-range threshold.
    error InvalidKeeperSet();

    /// @notice Thrown when a quorum threshold is out of range for a send, or an inbound message's quorum
    /// is below this router's minimum.
    error InvalidQuorum();

    /// @notice Thrown when a quorum send has duplicate adapters in its adapter set.
    error DuplicateAdapter();

    /// @notice Thrown when per-adapter fees mismatch the adapter set or their sum differs from msg.value.
    error InvalidFees();

    /// @notice Thrown when a message delivery is attempted for a destination chain other than localChainId.
    error WrongDestinationChain();

    /// @notice Emitted when an adapter's authorization status is updated.
    /// @param adapter Address of the message adapter.
    /// @param allowed True if adapter is authorized, false otherwise.
    event AdapterSet(address indexed adapter, bool allowed);

    /// @notice Emitted when the keeper set and acknowledgment threshold are updated.
    /// @param keepers New ordered list of keeper addresses.
    /// @param ackThreshold Number of keeper signatures required per acknowledgment.
    event KeepersSet(address[] keepers, uint8 ackThreshold);

    /// @notice Emitted when the minimum inbound delivery quorum is updated.
    /// @param minQuorum New minimum quorum floor.
    event MinQuorumSet(uint8 minQuorum);

    /// @notice Constructs the Router contract and initializes ownership and chain parameter settings.
    /// @dev Seeds a 1-of-1 keeper set with the provided keeper address.
    /// @param chainId_ Canonical EVM chain ID of the local deployment network.
    /// @param owner_ Address designated as initial contract owner.
    /// @param keeper_ Address designated as initial sole keeper for receipts.
    constructor(uint64 chainId_, address owner_, address keeper_) {
        _initializeOwner(owner_);
        localChainId = chainId_;
        if (keeper_ == address(0)) revert InvalidKeeperSet();
        keepers.push(keeper_);
        isKeeper[keeper_] = true;
        ackThreshold = 1;
        minQuorum = 1;
    }

    /// @notice Configures authorization for a cross-chain message adapter.
    /// @dev Only callable by contract owner. Emits AdapterSet event.
    /// @param adapter Address of adapter contract.
    /// @param allowed True to grant authorization, false to revoke.
    function setAdapter(address adapter, bool allowed) external onlyOwner {
        allowedAdapters[adapter] = allowed;
        emit AdapterSet(adapter, allowed);
    }

    /// @notice Replaces the keeper set and acknowledgment threshold.
    /// @dev Only callable by contract owner. Rejects empty sets, zero addresses, duplicates, and
    /// thresholds outside [1, keepers_.length]. Emits KeepersSet event.
    /// @param keepers_ New ordered list of keeper addresses.
    /// @param ackThreshold_ Number of keeper signatures required per acknowledgment.
    function setKeepers(address[] calldata keepers_, uint8 ackThreshold_) external onlyOwner {
        if (keepers_.length == 0 || ackThreshold_ == 0 || ackThreshold_ > keepers_.length) {
            revert InvalidKeeperSet();
        }

        uint256 oldLen = keepers.length;
        for (uint256 i = 0; i < oldLen; i++) {
            isKeeper[keepers[i]] = false;
        }
        delete keepers;

        for (uint256 i = 0; i < keepers_.length; i++) {
            address k = keepers_[i];
            if (k == address(0) || isKeeper[k]) revert InvalidKeeperSet();
            isKeeper[k] = true;
            keepers.push(k);
        }
        ackThreshold = ackThreshold_;

        emit KeepersSet(keepers_, ackThreshold_);
    }

    /// @notice Sets the minimum delivery quorum this router accepts for inbound messages.
    /// @dev Only callable by contract owner. A floor of 2+ ensures no single compromised adapter can
    /// execute a message alone. Emits MinQuorumSet event.
    /// @param minQuorum_ New minimum quorum floor (must be at least 1).
    function setMinQuorum(uint8 minQuorum_) external onlyOwner {
        if (minQuorum_ == 0) revert InvalidQuorum();
        minQuorum = minQuorum_;
        emit MinQuorumSet(minQuorum_);
    }

    /// @notice Returns the full ordered keeper set.
    /// @return The array of configured keeper addresses.
    function getKeepers() external view returns (address[] memory) {
        return keepers;
    }

    /// @notice Sends a cross-chain message to a destination chain via a single adapter (1-of-1 quorum).
    /// @dev Encodes message, assigns incremented nonce, sets status to Sent, and calls adapter.sendMessage.
    /// @param dstChainId Canonical destination network chain identifier.
    /// @param receiver Target contract address on the destination network.
    /// @param payload Opaque byte string to send to receiver.
    /// @param adapter Address of authorized adapter to route message through.
    /// @return messageId Deterministic 32-byte hash identifying the message.
    function sendMessage(uint64 dstChainId, address receiver, bytes calldata payload, address adapter)
        external
        payable
        override
        returns (bytes32 messageId)
    {
        if (!allowedAdapters[adapter]) {
            revert AdapterNotAllowed();
        }

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: localChainId,
            dstChainId: dstChainId,
            sender: msg.sender,
            receiver: receiver,
            nonce: ++nonce,
            quorum: 1,
            payload: payload
        });

        messageId = MessageLib.id(m);
        _status[messageId] = MessageStatus.Sent;

        bytes memory encoded = MessageLib.encode(m);
        IMessageAdapter(adapter).sendMessage{value: msg.value}(dstChainId, encoded);

        emit MessageSent(messageId, dstChainId, msg.sender, receiver, adapter, m.nonce);
        emit MessageDispatched(messageId, 1, encoded);
        return messageId;
    }

    /// @notice Sends one logical cross-chain message through multiple adapters with an M-of-N delivery quorum.
    /// @dev All adapters relay the same encoded message (same messageId). Fees are explicit per adapter and
    /// must sum to msg.value exactly, so the router never holds refundable ETH. Emits MessageSent per adapter
    /// and MessageDispatched once.
    /// @param dstChainId Canonical destination network chain identifier.
    /// @param receiver Target contract address on the destination network.
    /// @param payload Opaque byte string to send to receiver.
    /// @param adapters Distinct allowed adapter addresses to relay through (max 8).
    /// @param threshold Number of distinct adapter deliveries required before execution (1..adapters.length).
    /// @param fees Per-adapter fee amounts; fees[i] is forwarded to adapters[i].
    /// @return messageId Deterministic 32-byte hash identifying the message.
    function sendMessage(
        uint64 dstChainId,
        address receiver,
        bytes calldata payload,
        address[] calldata adapters,
        uint8 threshold,
        uint256[] calldata fees
    ) external payable override returns (bytes32 messageId) {
        _validateQuorumSend(adapters, threshold, fees);

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: localChainId,
            dstChainId: dstChainId,
            sender: msg.sender,
            receiver: receiver,
            nonce: ++nonce,
            quorum: threshold,
            payload: payload
        });

        messageId = MessageLib.id(m);
        _status[messageId] = MessageStatus.Sent;

        bytes memory encoded = MessageLib.encode(m);
        for (uint256 i = 0; i < adapters.length; i++) {
            IMessageAdapter(adapters[i]).sendMessage{value: fees[i]}(m.dstChainId, encoded);
            emit MessageSent(messageId, m.dstChainId, m.sender, m.receiver, adapters[i], m.nonce);
        }
        emit MessageDispatched(messageId, threshold, encoded);
        return messageId;
    }

    /// @dev Validates the adapter set, quorum threshold, and per-adapter fees for a quorum send.
    function _validateQuorumSend(address[] calldata adapters, uint8 threshold, uint256[] calldata fees) internal view {
        uint256 n = adapters.length;
        if (n == 0 || n > MAX_ADAPTERS) revert InvalidQuorum();
        if (threshold == 0 || threshold > n) revert InvalidQuorum();
        if (fees.length != n) revert InvalidFees();

        uint256 feeSum;
        for (uint256 i = 0; i < n; i++) {
            if (!allowedAdapters[adapters[i]]) revert AdapterNotAllowed();
            for (uint256 j = i + 1; j < n; j++) {
                if (adapters[i] == adapters[j]) revert DuplicateAdapter();
            }
            feeSum += fees[i];
        }
        if (feeSum != msg.value) revert InvalidFees();
    }

    /// @notice Queries the current lifecycle status of a cross-chain message.
    /// @param messageId Unique identifier of target message.
    /// @return Current status of message (None, Sent, Delivered, Acknowledged).
    function statusOf(bytes32 messageId) external view override returns (MessageStatus) {
        return _status[messageId];
    }

    /// @notice Queries the number of distinct adapter deliveries recorded for a message on this chain.
    /// @param messageId Unique identifier of target message.
    /// @return The count of distinct allowed adapters that have delivered this message.
    function deliveryCountOf(bytes32 messageId) external view override returns (uint8) {
        return _deliveryCount[messageId];
    }

    /// @notice Retries sending a cross-chain message using a new adapter.
    /// @dev Permissionless: the message must be in Sent status on this router, which means only the exact
    /// original bytes can be replayed (any tampering changes the message ID). The caller pays the adapter
    /// fee. Destination-side idempotency ensures that duplicate deliveries are safely handled. This enables
    /// keeper-driven automatic failover to fulfill delivery quorums.
    /// @param m The original Message struct to retry, including sender, receiver, payload, and nonce.
    /// @param adapter Address of the new adapter to attempt relay through this time.
    function retryMessage(MessageLib.Message calldata m, address adapter) external payable override {
        bytes32 id = MessageLib.id(m);
        if (_status[id] != MessageStatus.Sent) revert InvalidStatus();
        if (!allowedAdapters[adapter]) revert AdapterNotAllowed();

        IMessageAdapter(adapter).sendMessage{value: msg.value}(m.dstChainId, MessageLib.encode(m));

        emit MessageRetried(id, adapter);
    }

    /// @notice Delivers a cross-chain message on the destination chain, counting one vote per allowed adapter.
    /// @dev Callable only by allowed adapters. Each adapter can vote exactly once per messageId (repeats
    /// revert with AlreadyDelivered). The receiver is executed exactly once, when the vote count reaches the
    /// message's quorum threshold; votes arriving after execution are accepted silently so redundant bridge
    /// lanes are never poisoned. Reverts with WrongDestinationChain if the message is addressed to another
    /// chain and InvalidQuorum if the message's quorum is below this router's minQuorum floor.
    /// @param m The Message struct to deliver, containing source chain, destination chain, sender, receiver, and payload.
    function deliver(MessageLib.Message calldata m) external override {
        if (!allowedAdapters[msg.sender]) {
            revert AdapterNotAllowed();
        }
        if (m.dstChainId != localChainId) {
            revert WrongDestinationChain();
        }
        if (m.quorum == 0 || m.quorum < minQuorum) {
            revert InvalidQuorum();
        }

        bytes32 id = MessageLib.id(m);
        if (hasDelivered[id][msg.sender]) {
            revert AlreadyDelivered();
        }
        hasDelivered[id][msg.sender] = true;
        uint8 count = ++_deliveryCount[id];
        emit MessageDeliveryProgress(id, msg.sender, count, m.quorum);

        if (count < m.quorum) {
            return;
        }
        if (_status[id] != MessageStatus.None) {
            // Late vote after execution: normal in M-of-N operation, accepted silently.
            return;
        }

        _status[id] = MessageStatus.Delivered;
        emit MessageReceived(id, m.srcChainId, m.receiver);

        bool success;
        bytes32 rdh;

        try IBridgertonReceiver(m.receiver).onBridgertonMessage(id, m.srcChainId, m.sender, m.payload) returns (
            bytes memory ret
        ) {
            success = true;
            rdh = keccak256(ret);
        } catch {
            success = false;
            rdh = bytes32(0);
        }

        _receipts[id] =
            MessageLib.Receipt({messageId: id, dstChainId: localChainId, success: success, returnDataHash: rdh});

        emit MessageExecuted(id, m.srcChainId, success, rdh);
    }

    /// @notice Acknowledges execution of a delivered cross-chain message with M-of-N keeper signatures.
    /// @dev Verifies exactly `ackThreshold` signatures from distinct keepers over the receipt digest.
    /// Signatures must be ordered by strictly ascending recovered signer address, which enforces
    /// uniqueness without extra storage. Updates message status to Acknowledged and stores the receipt.
    /// Emits MessageAcknowledged event.
    /// @param r The Receipt struct containing messageId, dstChainId, success flag, and returnDataHash.
    /// @param signatures EIP-191 eth_sign signatures from distinct keepers, sorted by ascending signer address.
    function acknowledge(MessageLib.Receipt calldata r, bytes[] calldata signatures) external override {
        bytes32 id = r.messageId;
        if (_status[id] != MessageStatus.Sent) {
            revert InvalidStatus();
        }
        if (signatures.length != ackThreshold) {
            revert InvalidSignatureCount();
        }

        bytes32 digest = ECDSA.toEthSignedMessageHash(MessageLib.receiptDigest(r));
        address lastSigner = address(0);
        for (uint256 i = 0; i < signatures.length; i++) {
            address signer = ECDSA.recover(digest, signatures[i]);
            if (!isKeeper[signer] || signer <= lastSigner) {
                revert InvalidMultiSigKeeper();
            }
            lastSigner = signer;
        }

        _status[id] = MessageStatus.Acknowledged;
        _receipts[id] = r;

        emit MessageAcknowledged(id, r.success);
    }

    /// @notice Retrieves execution receipt for a delivered message.
    /// @param id The unique identifier of the message to query.
    /// @return The Receipt struct containing execution results and metadata for the message.
    function receiptOf(bytes32 id) external view override returns (MessageLib.Receipt memory) {
        return _receipts[id];
    }
}
