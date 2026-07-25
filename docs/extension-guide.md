# Bridgerton Extension Guide

This guide covers the three main extension points in the Bridgerton framework: adding a new message adapter, onboarding a new chain, and scaling the keeper.

## 1. Adding a Message Adapter

Message adapters are thin transport layers that move Bridgerton-encoded messages across specific bridge protocols. All adapters inherit from `BaseAdapter` and implement the same interface contract.

### Overview and Contract Template

An adapter must extend `BaseAdapter` and implement three functions:

```solidity
// From BaseAdapter
abstract contract BaseAdapter is IMessageAdapter, Ownable {
    IRouter public immutable router;
    mapping(uint64 => bytes32) public remoteAdapters;
    
    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal virtual;
    function _checkRemote(uint64 srcChainId, bytes32 claimed) internal view;
    function _deliverToRouter(bytes memory encodedMessage) internal;
}
```

Concrete adapters implement `_transport()` for outbound sending and expose an inbound callback (protocol-specific) that validates and delivers messages.

### Required Implementation Pattern

**1. Outbound: `_transport()` — Send the message via the bridge protocol**

```solidity
function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
    uint64 selector = chainToSelector[dstChainId];
    if (selector == 0) revert LaneNotConfigured(dstChainId);
    
    // Format message for the bridge protocol and send
    EVM2AnyMessage memory message = EVM2AnyMessage({
        receiver: abi.encode(address(uint160(uint256(remoteAdapters[dstChainId])))),
        data: encodedMessage,
        tokenAmounts: new EVMTokenAmount[](0),
        feeToken: address(0),
        extraArgs: ""
    });
    
    ccipRouter.ccipSend{value: msg.value}(selector, message);
}
```

**2. Inbound: Protocol callback — Receive message and deliver to Router**

```solidity
function ccipReceive(Any2EVMMessage calldata message) external {
    // (a) Verify caller is the protocol endpoint
    if (msg.sender != address(ccipRouter)) revert NotEndpoint();
    
    // Map protocol ID to canonical chain ID
    uint64 srcChainId = selectorToChain[message.sourceChainSelector];
    if (srcChainId == 0) revert LaneNotConfigured(message.sourceChainSelector);
    
    // (b) Validate remote adapter origin via _checkRemote
    address senderAddr = abi.decode(message.sender, (address));
    bytes32 claimed = bytes32(uint256(uint160(senderAddr)));
    _checkRemote(srcChainId, claimed);
    
    // (c) Deliver to Router
    _deliverToRouter(message.data);
}
```

**3. Lane-ID Mapping — Configure bidirectional protocol-specific chain identifiers**

Lane-ID mapping translates between Bridgerton's canonical EVM chain IDs and the bridge protocol's domain identifiers (e.g., CCIP selectors, LayerZero EIDs). The pattern is:

```solidity
// From CCIPAdapter
mapping(uint64 => uint64) public chainToSelector;      // EVM chainId → CCIP selector
mapping(uint64 => uint64) public selectorToChain;      // CCIP selector → EVM chainId

/// @notice Configures bidirectional mapping
function setLane(uint64 chainId, uint64 selector) external onlyOwner {
    chainToSelector[chainId] = selector;
    selectorToChain[selector] = chainId;
    emit LaneSet(chainId, selector);
}
```

**4. Fee Estimation — Return per-message transport cost**

```solidity
function estimateFee(uint64 dstChainId, bytes calldata encodedMessage) external view override returns (uint256) {
    uint64 selector = chainToSelector[dstChainId];
    if (selector == 0) revert LaneNotConfigured(dstChainId);
    
    EVM2AnyMessage memory message = EVM2AnyMessage({
        receiver: abi.encode(address(uint160(uint256(remoteAdapters[dstChainId])))),
        data: encodedMessage,
        tokenAmounts: new EVMTokenAmount[](0),
        feeToken: address(0),
        extraArgs: ""
    });
    
    return ccipRouter.getFee(selector, message);
}
```

### Transport-Level Parameters

**Key lesson from LayerZeroAdapter:** Transport-level parameters (e.g., executor options, gas limits) belong in the adapter, tunable by the owner, never hardcoded in the Router.

The Router's `sendMessage()` does not know or care about executor configuration. It passes the full value payload to the adapter and lets the adapter decide execution parameters:

```solidity
// LayerZeroAdapter manages executor options
bytes public defaultExecutorOptions = 
    hex"00030100001116e900";  // type-3 options, 500k gas

// Owner can update if needed
function setExecutorOptions(bytes calldata newOptions) external onlyOwner {
    defaultExecutorOptions = newOptions;
}

function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
    uint32 dstEid = chainToEid[dstChainId];
    if (dstEid == 0) revert LaneNotConfigured(dstChainId);
    
    MessagingParams memory params = MessagingParams({
        dstEid: dstEid,
        receiver: remoteAdapters[dstChainId],
        message: encodedMessage,
        options: defaultExecutorOptions,  // Owner-tunable
        payInLzToken: false
    });
    
    endpoint.send{value: msg.value}(params, msg.sender);
}
```

### Typical Adapter Size and Validation

A new adapter is typically **80–150 lines of Solidity**: inheritance from BaseAdapter, protocol-specific client interface, lane-ID mappings, and the three core functions (_transport, inbound callback, estimateFee). No business logic, no state machines—just glue.

Validation: Fork tests in `test/fork/` prove interface compatibility against live bridge endpoints. To validate a new adapter:

```bash
# From packages/contracts
set -a; . ../../.env; set +a
forge test --match-path 'test/fork/*' -vv
```

Fork tests import live bridge router ABIs and call actual endpoint methods to confirm the adapter's message encoding matches the protocol's expectations.

### Deployment and Wiring Checklist

1. **Deploy the adapter contract** — Constructor takes router address, protocol endpoint address, and owner.
2. **Call `router.setAdapter(adapterAddress, true)`** — Authorize the adapter on the Router.
3. **Set remote adapter on both chains:**
   - On Chain A: `adapter.setRemote(chainBId, chainBAdapterAddress)`
   - On Chain B: `adapter.setRemote(chainAId, chainAAdapterAddress)`
4. **Configure lane mappings on both chains:**
   - On Chain A: `adapter.setLane(chainBId, protocolSelector_chainB)`
   - On Chain B: `adapter.setLane(chainAId, protocolSelector_chainA)`

Once deployed and wired, a message sent via the new adapter will route idempotently end-to-end with no Router changes.

---

## 2. Adding a Chain

Adding a new chain to Bridgerton requires deploying the Router and adapters on the new chain, configuring trust relationships with existing chains, and updating the keeper and app configurations.

### On-Chain: Router and Adapters

For each new chain:

1. **Deploy the Router:**
   ```solidity
   Router router = new Router(
       newChainId,           // e.g., 137 for Polygon
       ownerAddress,         // governance address
       keeperAddress         // seed keeper (a 1-of-1 set)
   );
   // For a multi-keeper quorum and a delivery-quorum floor:
   router.setKeepers(keeperSet, ackThreshold);
   router.setMinQuorum(2);
   ```

2. **Deploy adapters** on the new chain for each protocol you want to bridge via (CCIP, LayerZero, Wormhole, etc.):
   ```solidity
   CCIPAdapter ccipAdapter = new CCIPAdapter(
       address(router),
       ccipRouterAddress,    // protocol endpoint on new chain
       ownerAddress
   );
   ```

3. **Configure trust from all existing chains to the new chain:**
   - On each existing chain's adapter, call `setRemote(newChainId, newChainAdapterAddress)` and `setLane(newChainId, newChainProtocolSelector)`.
   - Authorize the new adapter on each existing chain's Router: `router.setAdapter(newAdapterAddress, true)`.

4. **Configure trust from the new chain to all existing chains:**
   - On the new chain's adapters, call `setRemote(existingChainId, existingChainAdapterAddress)` and `setLane(existingChainId, existingChainProtocolSelector)` for each existing chain.
   - Authorize all new adapters on the new Router.

### Off-Chain: Keeper Configuration

In `packages/keeper/config.json`, add a `ChainConfig` entry for the new chain:

```json
{
  "chains": [
    {
      "chainId": 11155111,
      "name": "sepolia",
      "rpc": "https://rpc.sepolia.org",
      "router": "0x...",
      "adapters": { "ccip": "0x...", "layerzero": "0x..." },
      "finality": {
        "type": "blocks",
        "depth": 5
      }
    },
    {
      "chainId": 137,
      "name": "polygon",
      "rpc": "https://polygon-rpc.com",
      "router": "0x...",
      "adapters": { "ccip": "0x...", "layerzero": "0x..." },
      "finality": {
        "type": "blocks",
        "depth": 256
      }
    }
  ],
  "keeper": {
    "privateKey": "0x...",
    "role": "solo",
    "keeperAddresses": [],
    "ackThreshold": 1
  },
  "retry": { "enabled": true, "timeoutMs": 60000, "maxRetriesPerMessage": 3 },
  "ackTimeoutMs": 600000,
  "pollIntervalMs": 5000
}
```

The per-chain `adapters` map is the candidate pool for automatic delivery retries. Any topology works — the keeper routes acknowledgments by the `srcChainId` carried in `MessageExecuted` events, so there is no chain pairing to configure. (A legacy top-level `keeperPrivateKey` still loads as a solo keeper.)

**Finality Policy Options:**

- `{ "type": "blocks", "depth": N }` — Wait for N block confirmations before considering a message final. Use for proof-of-work or PoS chains without explicit finality tags.
- `{ "type": "finalized" }` — Use the chain's finalized block tag (Beacon API on Ethereum, equivalent on other PoS chains). This is preferred when available.

### Frontend: App Configuration

In `packages/app/src/chains.ts`, add the new chain:

```typescript
import { polygon } from 'viem/chains';

export const CHAINS = [
  {
    chain: sepolia,
    chainId: 11155111,
    name: 'Sepolia',
    router: (import.meta.env.VITE_ROUTER_11155111 ?? '0x0000000000000000000000000000000000000000') as `0x${string}`
  },
  {
    chain: polygon,
    chainId: 137,
    name: 'Polygon',
    router: (import.meta.env.VITE_ROUTER_137 ?? '0x0000000000000000000000000000000000000000') as `0x${string}`
  },
] as const;
```

And in your `.env.local` for development (or CI/CD for production), provide router and adapter addresses:

```bash
VITE_ROUTER_11155111=0x...
VITE_ROUTER_137=0x...
VITE_ADAPTERS_11155111={"ccip":"0x...","layerzero":"0x..."}
VITE_ADAPTERS_137={"ccip":"0x...","layerzero":"0x..."}
```

---

## 3. Replacing or Scaling the Keeper

The keeper is an off-chain observation and signing service. The contracts require only one interface: `acknowledge(receipt, signatures)`, where each signature is an EIP-191 message over the receipt digest. Since 0.2 the Router verifies an M-of-N quorum natively, and the keeper daemon ships the aggregation machinery — scaling from one keeper to a quorum is configuration, not code.

### Receipt Digest and Signature Byte Compatibility

The keeper and Router must compute the same digest. The contract specifies:

```solidity
// From MessageLib.sol in contracts
function receiptDigest(Receipt memory r) internal pure returns (bytes32) {
    return keccak256(abi.encode(r.messageId, r.dstChainId, r.success, r.returnDataHash));
}

// From Router.sol
bytes32 digest = ECDSA.toEthSignedMessageHash(MessageLib.receiptDigest(r));
address lastSigner = address(0);
for (uint256 i = 0; i < signatures.length; i++) {
    address signer = ECDSA.recover(digest, signatures[i]);
    if (!isKeeper[signer] || signer <= lastSigner) {
        revert InvalidMultiSigKeeper();
    }
    lastSigner = signer;
}
```

The keeper (packages/keeper) must produce an identical digest and EIP-191 signature:

```typescript
// From packages/keeper/src/signer.ts
export function ackDigest(r: AckReceipt): `0x${string}` {
  return keccak256(
    encodeAbiParameters(parseAbiParameters('bytes32, uint64, bool, bytes32'), [
      r.messageId,
      r.dstChainId,
      r.success,
      r.returnDataHash,
    ]),
  );
}

export async function signAck(r: AckReceipt, account: LocalAccount): Promise<`0x${string}`> {
  return account.signMessage({
    message: { raw: ackDigest(r) },
  });
}
```

**Byte Compatibility Guard:** The pinned-vector test in `packages/keeper/test/signer.test.ts` freezes this encoding forever. If you change the ABI parameter order or encoding scheme, the test breaks before any signature mismatch reaches the chain:

```typescript
// signer.test.ts
it('ABI encoding matches pinned values for Router.sol compatibility', async () => {
  const receipt: AckReceipt = {
    messageId: '0x1111...',
    dstChainId: 2n,
    success: true,
    returnDataHash: '0x2222...',
  };
  
  const PINNED_DIGEST = '0x7e3a8775113dfb479de55adad0ecf8576f0334f6a07d3d9f43b361b1c7873bcb';
  const PINNED_SIGNATURE = '0xbb0f2d2187bcbf1b61d21992be63827e8df178313ea28cb97877984eeb81787a7ce926f3010e3514ee2a236c743d58f76e1fef4ef6cecf78f70ba223df7d53241b';
  
  const digest = ackDigest(receipt);
  const signature = await signAck(receipt, testAccount);
  
  expect(digest).toBe(PINNED_DIGEST);
  expect(signature).toBe(PINNED_SIGNATURE);
});
```

### Pipeline Injection and Component Swapping

The keeper pipeline is entirely injectable via the `PipelineDeps` interface in `packages/keeper/src/pipeline.ts`:

```typescript
export interface PipelineDeps {
  queue: ObservationQueue;
  finality: {
    latestBlock(chainId: number): Promise<bigint>;
    finalizedBlock(chainId: number): Promise<bigint>;
    policyFor(chainId: number): ChainConfig['finality'];
  };
  verify(o: Observation): Promise<AckReceipt | null>;
  sign(r: AckReceipt): Promise<`0x${string}`>;
  sendAck(o: Observation, r: AckReceipt, sig: `0x${string}`): Promise<`0x${string}`>;
  log?: (msg: string) => void;
}
```

Each pipeline stage is a dependency. To replace a component (e.g., finality policy, signing, transmission), inject a different implementation without touching the core tick function. Example:

- **Custom finality logic?** Implement `finality.latestBlock` and `finality.finalizedBlock` against your own chain indexer.
- **Custom signing?** Inject a `sign` function that uses a hardware wallet or multi-sig aggregator.
- **Custom queue?** The in-memory `ObservationQueue` is swappable for Redis, PostgreSQL, or any persistent store (see queue.ts TSDoc).

### Multi-Keeper Quorum (M-of-N Signatures) — implemented in 0.2

What earlier versions of this guide sketched as a blueprint is now the shipped implementation. The Router's `acknowledge(receipt, signatures)` verifies exactly `ackThreshold` signatures in strictly ascending signer order against the owner-managed keeper set (`setKeepers(address[], uint8)`); single-keeper mode is a 1-of-1 set submitting a one-element array. **No Router redeployment is required** to change the quorum — just call `setKeepers` with the new set and threshold on each chain.

To run a 2-of-3 keeper quorum:

1. On every Router: `setKeepers([k1, k2, k3], 2)`.
2. Run one keeper process per key. One is the **aggregator**:

   ```json
   "keeper": {
     "privateKey": "0x<k1>",
     "role": "aggregator",
     "listenPort": 9500,
     "keeperAddresses": ["0x<K1>", "0x<K2>", "0x<K3>"],
     "ackThreshold": 2
   }
   ```

   The others are **followers**:

   ```json
   "keeper": {
     "privateKey": "0x<k2>",
     "role": "follower",
     "aggregatorUrl": "http://aggregator-host:9500",
     "keeperAddresses": ["0x<K1>", "0x<K2>", "0x<K3>"],
     "ackThreshold": 2
   }
   ```

Every keeper independently observes, verifies, and signs. Followers POST signatures to the aggregator's `/ack-signatures` endpoint (`packages/keeper/src/aggHttp.ts`) and re-post on timeout while the source router still reports `Sent`. The aggregator's `SigCollector` (`packages/keeper/src/sigCollector.ts`) verifies each signature against the keeper set, buckets by receipt digest so disagreeing outcomes never mix, and submits the ascending-sorted quorum on-chain. The aggregator is a liveness-only single point of failure — it cannot forge anything, and follower re-posting recovers its in-memory state after a restart.

Enable `retry.enabled` on the aggregator (or a solo keeper) to also get automatic delivery failover: stalled below-quorum messages are re-transmitted through untried adapters via the permissionless `retryMessage`.

### ObservationQueue and Persistent Storage

The current keeper uses an in-memory `ObservationQueue`. For production multi-keeper scenarios, replace it with a persistent store:

```typescript
// From packages/keeper/src/queue.ts TSDoc
/**
 * In-memory queue for managing cross-chain message observations.
 * Maintains a set of seen message IDs for deduplication across the instance lifetime.
 *
 * @remarks
 * This in-memory implementation is deliberately swappable for a persistent store
 * (e.g., Redis or PostgreSQL) in a multi-keeper future.
 */
export class ObservationQueue {
  push(o: Observation): boolean { ... }
  pull(isReady: (o: Observation) => boolean): Observation[] { ... }
  requeue(o: Observation): void { ... }
}
```

Drop in a Redis-backed queue that persists observations across keeper restarts and allows multiple keeper instances to read/write the same queue. The tick function signature and semantics remain unchanged.
