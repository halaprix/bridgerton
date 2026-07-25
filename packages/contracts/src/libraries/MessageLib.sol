// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @notice Status of a cross-chain message throughout its execution lifecycle.
enum MessageStatus {
    None,
    Sent,
    Delivered,
    Acknowledged
}

/// @title MessageLib
/// @notice Library for Bridgerton cross-chain message encoding, decoding, and digest computations.
/// @dev Provides canonical data structures and helper utilities for cross-chain messaging primitives.
library MessageLib {
    /// @notice Canonical cross-chain message payload structure.
    /// @param srcChainId Identifier of the source blockchain domain.
    /// @param dstChainId Identifier of the destination blockchain domain.
    /// @param sender Original sender contract or account address on source chain.
    /// @param receiver Target recipient contract address on destination chain.
    /// @param nonce Monotonically incrementing per-source-router sequence number.
    /// @param quorum Number of distinct adapter deliveries required before destination execution (M of N).
    /// @param payload Arbitrary message data byte payload.
    struct Message {
        uint64 srcChainId;
        uint64 dstChainId;
        address sender;
        address receiver;
        uint64 nonce;
        uint8 quorum;
        bytes payload;
    }

    /// @notice Execution receipt structure for an executed cross-chain message.
    /// @param messageId Unique identifier of the executed message.
    /// @param dstChainId Identifier of the destination blockchain domain where execution occurred.
    /// @param success Flag indicating whether message execution succeeded.
    /// @param returnDataHash Hash of the return data payload produced upon execution.
    struct Receipt {
        bytes32 messageId;
        uint64 dstChainId;
        bool success;
        bytes32 returnDataHash;
    }

    /// @notice Computes the unique deterministic identifier for a cross-chain message.
    /// @dev Derives the message ID by hashing the message fields along with the keccak256 hash of its payload:
    /// keccak256(abi.encode(m.srcChainId, m.dstChainId, m.sender, m.receiver, m.nonce, m.quorum, keccak256(m.payload))).
    /// The quorum threshold is bound into the ID so a relaying adapter cannot lower it without producing a
    /// different message ID that will never accumulate honest deliveries.
    /// @param m The cross-chain message struct to compute the identifier for.
    /// @return The 32-byte cryptographic hash identifier of the message.
    function id(Message memory m) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(m.srcChainId, m.dstChainId, m.sender, m.receiver, m.nonce, m.quorum, keccak256(m.payload))
        );
    }

    /// @notice Computes the cryptographic digest for an execution receipt.
    /// @dev Hashes receipt details via keccak256(abi.encode(r.messageId, r.dstChainId, r.success, r.returnDataHash)).
    /// @param r The execution receipt struct to derive a digest for.
    /// @return The 32-byte cryptographic digest of the receipt.
    function receiptDigest(Receipt memory r) internal pure returns (bytes32) {
        return keccak256(abi.encode(r.messageId, r.dstChainId, r.success, r.returnDataHash));
    }

    /// @notice ABI-encodes a Message struct into raw bytes.
    /// @dev Uses standard EVM abi.encode(m) serialization.
    /// @param m The message struct to encode.
    /// @return The abi-encoded byte sequence representing the message.
    function encode(Message memory m) internal pure returns (bytes memory) {
        return abi.encode(m);
    }

    /// @notice Decodes a raw byte payload back into a Message struct.
    /// @dev Uses abi.decode(data, (Message)) for deserialization.
    /// @param data The abi-encoded byte sequence to decode.
    /// @return m The decoded Message struct.
    function decode(bytes memory data) internal pure returns (Message memory) {
        return abi.decode(data, (Message));
    }
}
