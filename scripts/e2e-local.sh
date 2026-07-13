#!/usr/bin/env bash
set -euo pipefail

# Bypass sandbox HTTP proxy for local RPC connections
export NO_PROXY="127.0.0.1,localhost"
export no_proxy="127.0.0.1,localhost"
unset HTTP_PROXY HTTPS_PROXY http_proxy https_proxy || true

# Determine repository root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TMP_DIR="$PROJECT_ROOT/.e2e-tmp"

mkdir -p "$TMP_DIR"

ANVIL_A_PID=""
ANVIL_B_PID=""
RELAY_PID=""
KEEPER_PID=""
KEEPER_CFG_FILE=""

cleanup() {
  local exit_code=$?
  echo "[e2e] Cleaning up background processes..."
  [ -n "$RELAY_PID" ] && kill "$RELAY_PID" 2>/dev/null || true
  [ -n "$KEEPER_PID" ] && kill "$KEEPER_PID" 2>/dev/null || true
  [ -n "$ANVIL_A_PID" ] && kill "$ANVIL_A_PID" 2>/dev/null || true
  [ -n "$ANVIL_B_PID" ] && kill "$ANVIL_B_PID" 2>/dev/null || true
  rm -rf "$TMP_DIR"
  exit "$exit_code"
}
trap cleanup EXIT INT TERM

echo "[e2e] Starting Anvil instance for Chain A (port 8545, chain-id 31337)..."
anvil --chain-id 31337 --port 8545 > "$TMP_DIR/anvil_a.log" 2>&1 &
ANVIL_A_PID=$!

echo "[e2e] Starting Anvil instance for Chain B (port 8546, chain-id 31338)..."
anvil --chain-id 31338 --port 8546 > "$TMP_DIR/anvil_b.log" 2>&1 &
ANVIL_B_PID=$!

echo "[e2e] Waiting for Anvil RPC endpoints..."
for i in $(seq 1 30); do
  if cast block-number --rpc-url http://127.0.0.1:8545 >/dev/null 2>&1 && \
     cast block-number --rpc-url http://127.0.0.1:8546 >/dev/null 2>&1; then
    echo "[e2e] Both Anvil RPCs are responsive."
    break
  fi
  sleep 0.5
done

echo "[e2e] Building @bridgerton/keeper package..."
(
  cd "$PROJECT_ROOT"
  pnpm --filter @bridgerton/keeper build
)

echo "[e2e] Computing deterministic addresses..."
ROUTER_A=$(cast compute-address 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 --nonce 0 | awk '{print $3}')
ADAPTER_A=$(cast compute-address 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 --nonce 1 | awk '{print $3}')
ROUTER_B="$ROUTER_A"
ADAPTER_B="$ADAPTER_A"

echo "[e2e] Router Address:  $ROUTER_A"
echo "[e2e] Adapter Address: $ADAPTER_A"

echo "[e2e] Deploying contracts on Chain A (31337)..."
(
  cd "$PROJECT_ROOT/packages/contracts"
  CHAIN_ID_LOCAL=31337 CHAIN_ID_PEER=31338 PEER_ADAPTER="$ADAPTER_B" \
  forge script script/DeployLocal.s.sol --broadcast --rpc-url http://127.0.0.1:8545 > "$TMP_DIR/deploy_a.log" 2>&1
)

echo "[e2e] Deploying contracts on Chain B (31338)..."
(
  cd "$PROJECT_ROOT/packages/contracts"
  CHAIN_ID_LOCAL=31338 CHAIN_ID_PEER=31337 PEER_ADAPTER="$ADAPTER_A" \
  forge script script/DeployLocal.s.sol --broadcast --rpc-url http://127.0.0.1:8546 > "$TMP_DIR/deploy_b.log" 2>&1
)

echo "[e2e] Starting relay bridge script..."
RPC_A="http://127.0.0.1:8545" \
RPC_B="http://127.0.0.1:8546" \
ADAPTER_A="$ADAPTER_A" \
ADAPTER_B="$ADAPTER_B" \
node "$PROJECT_ROOT/scripts/relay.mjs" > "$TMP_DIR/relay.log" 2>&1 &
RELAY_PID=$!

KEEPER_CFG_FILE="$TMP_DIR/keeper_cfg.json"
cat <<EOF > "$KEEPER_CFG_FILE"
{
  "chains": [
    {
      "chainId": 31337,
      "name": "chain-a",
      "rpc": "http://127.0.0.1:8545",
      "router": "$ROUTER_A",
      "finality": {
        "type": "blocks",
        "depth": 2
      }
    },
    {
      "chainId": 31338,
      "name": "chain-b",
      "rpc": "http://127.0.0.1:8546",
      "router": "$ROUTER_B",
      "finality": {
        "type": "blocks",
        "depth": 2
      }
    }
  ],
  "keeperPrivateKey": "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d",
  "ackTimeoutMs": 60000,
  "pollIntervalMs": 1000
}
EOF

echo "[e2e] Starting real keeper daemon..."
node "$PROJECT_ROOT/packages/keeper/dist/index.js" "$KEEPER_CFG_FILE" > "$TMP_DIR/keeper.log" 2>&1 &
KEEPER_PID=$!

echo "[e2e] Dispatching cross-chain message from Chain A -> Chain B..."
RECEIVER="$ROUTER_B"
PAYLOAD=$(cast from-utf8 "hello e2e")

TX_RECEIPT=$(cast send "$ROUTER_A" "sendMessage(uint64,address,bytes,address)" 31338 "$RECEIVER" "$PAYLOAD" "$ADAPTER_A" --value 0 --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 --rpc-url http://127.0.0.1:8545 --json)

MSG_ID=$(echo "$TX_RECEIPT" | jq -r '.logs[] | select(.topics[0] == "0xfa593494189394b2c0c4c195c0411c4d59ca55c80d3f6f100ebd9ef0d6362300") | .topics[1]')

echo "[e2e] Sent messageId: $MSG_ID"
echo "[e2e] Polling lifecycle status (Sent -> Delivered -> Acknowledged)..."

TIMEOUT=90
ELAPSED=0
DELIVERED_LOGGED=false

while [ $ELAPSED -lt $TIMEOUT ]; do
  cast rpc anvil_mine 1 --rpc-url http://127.0.0.1:8545 >/dev/null 2>&1 || true
  cast rpc anvil_mine 1 --rpc-url http://127.0.0.1:8546 >/dev/null 2>&1 || true

  STATUS_A=$(cast call "$ROUTER_A" "statusOf(bytes32)(uint8)" "$MSG_ID" --rpc-url http://127.0.0.1:8545 2>/dev/null | tr -d '[:space:]' || echo "0")
  STATUS_B=$(cast call "$ROUTER_B" "statusOf(bytes32)(uint8)" "$MSG_ID" --rpc-url http://127.0.0.1:8546 2>/dev/null | tr -d '[:space:]' || echo "0")

  if [ "$STATUS_B" -ge 2 ] && [ "$DELIVERED_LOGGED" = false ]; then
    echo "[e2e] Progress: Sent -> Delivered (statusOf on Chain B Router is $STATUS_B)"
    DELIVERED_LOGGED=true
  fi

  if [ "$STATUS_A" -eq 3 ]; then
    echo "[e2e] Progress: Delivered -> Acknowledged (statusOf on Chain A Router is 3)"
    echo "[e2e] SUCCESS: End-to-end cross-chain messaging lifecycle completed!"
    exit 0
  fi

  sleep 1
  ELAPSED=$((ELAPSED + 1))
done

echo "[e2e] ERROR: Timeout reached waiting for message acknowledgment!"
echo "=== Last 30 lines of keeper log ==="
tail -n 30 "$TMP_DIR/keeper.log" || true
echo "=== Last 30 lines of relay log ==="
tail -n 30 "$TMP_DIR/relay.log" || true
exit 1
