# @bridgerton/contracts

Smart contract suite for the Bridgerton cross-chain messaging framework. Implements the core routing protocol, message adapters for multiple bridge protocols (CCIP, LayerZero, Wormhole), and interface definitions.

## Purpose

Bridgerton contracts are the on-chain foundation for deterministic, idempotent cross-chain message routing:

- **Router**: One instance per chain. Owns message ID generation, delivery-quorum vote counting, idempotency enforcement, receipt storage, receiver execution, and M-of-N keeper acknowledgment verification.
- **Adapters**: Transport layer contracts that move Router-encoded messages across specific bridge protocols. Extend `BaseAdapter` and implement protocol-specific logic.
- **Message Library**: Core data structures and digest computations for cross-chain messages.

## File Organization

```
src/
├── Router.sol                          # Main protocol contract
├── libraries/
│   └── MessageLib.sol                  # Message ID, receipt, and digest utilities
├── interfaces/
│   ├── IRouter.sol                     # Router interface
│   ├── IMessageAdapter.sol             # Adapter interface
│   ├── IBridgertonReceiver.sol         # Receiver contract interface
│   └── ITokenAdapter.sol               # Token transfer interface (stub)
└── adapters/
    ├── BaseAdapter.sol                 # Abstract adapter base class
    ├── CCIPAdapter.sol                 # Chainlink CCIP transport
    ├── LayerZeroAdapter.sol            # LayerZero V2 transport
    └── WormholeAdapter.sol             # Wormhole transport

test/
├── Router.t.sol                        # Core Router tests
├── RouterReceive.t.sol                 # Message delivery tests
├── RouterRetry.t.sol                   # Retry and idempotency tests
├── RouterQuorum.t.sol                  # M-of-N delivery quorum tests
├── RouterAckMultiSig.t.sol             # Keeper set + multisig acknowledgment tests
├── MessageLib.t.sol                    # Library encoding/decoding tests
├── Integration.t.sol                   # End-to-end integration tests (incl. quorum + failover)
└── fork/
    ├── CCIPAdapter.fork.t.sol          # CCIP adapter fork tests
    ├── LayerZeroAdapter.fork.t.sol     # LayerZero adapter fork tests
    └── WormholeAdapter.fork.t.sol      # Wormhole adapter fork tests
```

## Building and Testing

### Build

```bash
forge build
```

### Unit Tests

```bash
forge test
```

### Fork Tests

Fork tests validate adapter interface compatibility against live bridge endpoints. Requires RPC URLs configured in `.env`:

```bash
# Source .env to load RPC URLs, then run fork tests
set -a; . ../../.env; set +a
forge test --match-path 'test/fork/*' -vv
```

## Key Protocol Invariants

**Idempotency and Vote Counting**: Each allowed adapter contributes exactly one delivery vote per message ID (repeats revert). The receiver executes exactly once — when the vote count reaches the message's quorum threshold; late votes are accepted silently and never re-execute.

**Delivery Quorum**: A quorum send fans identical bytes through up to 8 adapters; the threshold M is hashed into the message ID (tamper-evident), and the owner-set `minQuorum` floor lets a chain refuse low-quorum inbound traffic. Per-adapter fees are explicit and must sum to `msg.value`.

**Permissionless Retry**: `retryMessage` re-transmits only bytes already registered as Sent, at the caller's expense — the primitive behind keeper-driven failover.

**Destination Chain Validation**: Every message explicitly specifies its destination chain ID. The Router verifies `message.dstChainId == localChainId` before executing. A message routed to the wrong chain is rejected.

**Adapter Allowlist**: The Router maintains a mapping of allowed adapters (`allowedAdapters[adapterAddress]`). Only authorized adapters can call `deliver()` and `sendMessage()`.

**Keeper Quorum Verification**: Acknowledgments carry exactly `ackThreshold` ECDSA signatures over the receipt digest (`MessageLib.receiptDigest`), ordered by strictly ascending signer address; each must recover to a member of the owner-managed keeper set (`setKeepers`). A single keeper is a 1-of-1 set.

## Documentation

- [Architecture](../../docs/architecture.md) — System overview, component descriptions, and message lifecycle.
- [Security Analysis](../../docs/security.md) — Detailed examination of idempotency, replay protection, and reorg handling.
- [Extension Guide](../../docs/extension-guide.md) — Instructions for adding adapters, chains, and scaling the keeper.
