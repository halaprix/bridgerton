#!/usr/bin/env bash
set -euo pipefail

# Bridgerton 0.2 end-to-end proof:
#   3 chains (31337/31338/31339) x 3 simulated bridges x 3 keepers (1 aggregator + 2 followers)
#   2-of-3 delivery quorum and 2-of-3 keeper acknowledgment quorum.
#
# Scenario A: quorum send A -> C through bridges 0+1, multisig-acked back on A.
# Scenario B: bridge 1 is killed; the keeper auto-retries via bridge 2 to fulfill quorum.

# Bypass sandbox HTTP proxy for local RPC connections
export NO_PROXY="127.0.0.1,localhost"
export no_proxy="127.0.0.1,localhost"
unset HTTP_PROXY HTTPS_PROXY http_proxy https_proxy || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TMP_DIR="$PROJECT_ROOT/.e2e-tmp"

mkdir -p "$TMP_DIR"

CHAIN_IDS=(31337 31338 31339)
PORTS=(8545 8546 8547)
RPCS=("http://127.0.0.1:8545" "http://127.0.0.1:8546" "http://127.0.0.1:8547")

DEPLOYER_PK="0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"
USER_PK="$DEPLOYER_PK"

# Anvil accounts 1-3: keepers (aggregator + 2 followers)
KEEPER_ADDR_1="0x70997970C51812dc3A010C7d01b50e0d17dc79C8"
KEEPER_PK_1="0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d"
KEEPER_ADDR_2="0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC"
KEEPER_PK_2="0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a"
KEEPER_ADDR_3="0x90F79bf6EB2c4f870365E785982E1f101E93b906"
KEEPER_PK_3="0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6"

# Anvil accounts 4-6: one relayer per simulated bridge (avoids nonce races)
RELAYER_ADDR_0="0x15d34AAf54267DB7D7c367839AAf71A00a2C6A65"
RELAYER_PK_0="0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a"
RELAYER_ADDR_1="0x9965507D1a55bcC2695C58ba16FB37d819B0A4dc"
RELAYER_PK_1="0x8b3a350cf5c34c9194ca85829a2df0ec3153be0318b5e2d3348e872092edffba"
RELAYER_ADDR_2="0x976EA74026E726554dB657fA54763abd0C3a0aa9"
RELAYER_PK_2="0x92db14e403b83dfe3df233f83dfa3a0d7096f21ca9b0d6d6b8d88b2b4ec1564e"

MESSAGE_SENT_TOPIC="0xfa593494189394b2c0c4c195c0411c4d59ca55c80d3f6f100ebd9ef0d6362300"

ANVIL_PIDS=()
BRIDGE_PIDS=()
KEEPER_PIDS=()

cleanup() {
  local exit_code=$?
  echo "[e2e] Cleaning up background processes..."
  for pid in "${KEEPER_PIDS[@]:-}" "${BRIDGE_PIDS[@]:-}" "${ANVIL_PIDS[@]:-}"; do
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  done
  rm -rf "$TMP_DIR"
  exit "$exit_code"
}
trap cleanup EXIT INT TERM

mine_all() {
  for rpc in "${RPCS[@]}"; do
    cast rpc anvil_mine 1 --rpc-url "$rpc" >/dev/null 2>&1 || true
  done
}

# ---------------------------------------------------------------------------
# Chains
# ---------------------------------------------------------------------------
for i in 0 1 2; do
  echo "[e2e] Starting Anvil for chain ${CHAIN_IDS[$i]} (port ${PORTS[$i]})..."
  anvil --chain-id "${CHAIN_IDS[$i]}" --port "${PORTS[$i]}" > "$TMP_DIR/anvil_$i.log" 2>&1 &
  ANVIL_PIDS+=($!)
done

echo "[e2e] Waiting for Anvil RPC endpoints..."
for _ in $(seq 1 30); do
  if cast block-number --rpc-url "${RPCS[0]}" >/dev/null 2>&1 && \
     cast block-number --rpc-url "${RPCS[1]}" >/dev/null 2>&1 && \
     cast block-number --rpc-url "${RPCS[2]}" >/dev/null 2>&1; then
    echo "[e2e] All Anvil RPCs are responsive."
    break
  fi
  sleep 0.5
done

echo "[e2e] Building @bridgerton/keeper package..."
(
  cd "$PROJECT_ROOT"
  pnpm --filter @bridgerton/keeper build
)

# ---------------------------------------------------------------------------
# Contracts: Router + 3 adapters per chain, 2-of-3 keeper set
# ---------------------------------------------------------------------------
for i in 0 1 2; do
  peers=""
  for j in 0 1 2; do
    [ "$j" != "$i" ] && peers="${peers:+$peers,}${CHAIN_IDS[$j]}"
  done
  echo "[e2e] Deploying contracts on chain ${CHAIN_IDS[$i]} (peers: $peers)..."
  (
    cd "$PROJECT_ROOT/packages/contracts"
    CHAIN_ID_LOCAL="${CHAIN_IDS[$i]}" \
    PEER_CHAIN_IDS="$peers" \
    NUM_ADAPTERS=3 \
    KEEPER_ADDRESSES="$KEEPER_ADDR_1,$KEEPER_ADDR_2,$KEEPER_ADDR_3" \
    ACK_THRESHOLD=2 \
    RELAYER_ADDRESSES="$RELAYER_ADDR_0,$RELAYER_ADDR_1,$RELAYER_ADDR_2" \
    forge script script/DeployLocal.s.sol --broadcast --slow --rpc-url "${RPCS[$i]}" > "$TMP_DIR/deploy_$i.log" 2>&1
  )
done

ROUTER=$(grep -o 'ROUTER_ADDRESS=0x[0-9a-fA-F]*' "$TMP_DIR/deploy_0.log" | cut -d= -f2)
ADAPTER_0=$(grep -o 'ADAPTER_ADDRESS_0=0x[0-9a-fA-F]*' "$TMP_DIR/deploy_0.log" | cut -d= -f2)
ADAPTER_1=$(grep -o 'ADAPTER_ADDRESS_1=0x[0-9a-fA-F]*' "$TMP_DIR/deploy_0.log" | cut -d= -f2)
ADAPTER_2=$(grep -o 'ADAPTER_ADDRESS_2=0x[0-9a-fA-F]*' "$TMP_DIR/deploy_0.log" | cut -d= -f2)

echo "[e2e] Router (all chains):  $ROUTER"
echo "[e2e] Adapters (all chains): $ADAPTER_0 $ADAPTER_1 $ADAPTER_2"

# Deterministic deploys must land identically on every chain.
for i in 1 2; do
  other_router=$(grep -o 'ROUTER_ADDRESS=0x[0-9a-fA-F]*' "$TMP_DIR/deploy_$i.log" | cut -d= -f2)
  if [ "$other_router" != "$ROUTER" ]; then
    echo "[e2e] ERROR: Router address mismatch on chain ${CHAIN_IDS[$i]} ($other_router != $ROUTER)"
    exit 1
  fi
done

# ---------------------------------------------------------------------------
# Bridges: one process per bridge, spanning all three chains via adapter k
# ---------------------------------------------------------------------------
start_bridge() {
  local index=$1 adapter=$2 relayer_key=$3
  BRIDGE_NAME="bridge$index" \
  BRIDGE_CONFIG="[
    {\"chainId\": ${CHAIN_IDS[0]}, \"rpc\": \"${RPCS[0]}\", \"adapter\": \"$adapter\"},
    {\"chainId\": ${CHAIN_IDS[1]}, \"rpc\": \"${RPCS[1]}\", \"adapter\": \"$adapter\"},
    {\"chainId\": ${CHAIN_IDS[2]}, \"rpc\": \"${RPCS[2]}\", \"adapter\": \"$adapter\"}
  ]" \
  RELAYER_KEY="$relayer_key" \
  node "$PROJECT_ROOT/scripts/relay.mjs" > "$TMP_DIR/bridge_$index.log" 2>&1 &
  BRIDGE_PIDS+=($!)
}

echo "[e2e] Starting 3 bridge processes..."
start_bridge 0 "$ADAPTER_0" "$RELAYER_PK_0"
start_bridge 1 "$ADAPTER_1" "$RELAYER_PK_1"
start_bridge 2 "$ADAPTER_2" "$RELAYER_PK_2"

# ---------------------------------------------------------------------------
# Keepers: 1 aggregator (with auto-retry) + 2 followers, 2-of-3 ack quorum
# ---------------------------------------------------------------------------
chains_json() {
  local entries=""
  for i in 0 1 2; do
    entries="${entries:+$entries,}
    {
      \"chainId\": ${CHAIN_IDS[$i]},
      \"name\": \"chain-$i\",
      \"rpc\": \"${RPCS[$i]}\",
      \"router\": \"$ROUTER\",
      \"adapters\": {
        \"bridge0\": \"$ADAPTER_0\",
        \"bridge1\": \"$ADAPTER_1\",
        \"bridge2\": \"$ADAPTER_2\"
      },
      \"finality\": { \"type\": \"blocks\", \"depth\": 2 }
    }"
  done
  echo "[$entries
  ]"
}

KEEPER_LIST="[\"$KEEPER_ADDR_1\", \"$KEEPER_ADDR_2\", \"$KEEPER_ADDR_3\"]"

cat > "$TMP_DIR/keeper_aggregator.json" <<EOF
{
  "chains": $(chains_json),
  "keeper": {
    "privateKey": "$KEEPER_PK_1",
    "role": "aggregator",
    "listenPort": 9500,
    "keeperAddresses": $KEEPER_LIST,
    "ackThreshold": 2
  },
  "retry": { "enabled": true, "timeoutMs": 8000, "maxRetriesPerMessage": 3 },
  "ackTimeoutMs": 60000,
  "pollIntervalMs": 1000
}
EOF

for n in 2 3; do
  pk_var="KEEPER_PK_$n"
  cat > "$TMP_DIR/keeper_follower_$n.json" <<EOF
{
  "chains": $(chains_json),
  "keeper": {
    "privateKey": "${!pk_var}",
    "role": "follower",
    "aggregatorUrl": "http://127.0.0.1:9500",
    "keeperAddresses": $KEEPER_LIST,
    "ackThreshold": 2
  },
  "retry": { "enabled": false, "timeoutMs": 8000, "maxRetriesPerMessage": 3 },
  "ackTimeoutMs": 30000,
  "pollIntervalMs": 1000
}
EOF
done

echo "[e2e] Starting keeper daemons (1 aggregator + 2 followers)..."
node "$PROJECT_ROOT/packages/keeper/dist/index.js" "$TMP_DIR/keeper_aggregator.json" > "$TMP_DIR/keeper_aggregator.log" 2>&1 &
KEEPER_PIDS+=($!)
sleep 1
for n in 2 3; do
  node "$PROJECT_ROOT/packages/keeper/dist/index.js" "$TMP_DIR/keeper_follower_$n.json" > "$TMP_DIR/keeper_follower_$n.log" 2>&1 &
  KEEPER_PIDS+=($!)
done

dump_logs() {
  for log in keeper_aggregator keeper_follower_2 keeper_follower_3 bridge_0 bridge_1 bridge_2; do
    echo "=== Last 20 lines of $log.log ==="
    tail -n 20 "$TMP_DIR/$log.log" 2>/dev/null || true
  done
}

send_quorum_message() {
  local src_rpc=$1 dst_chain=$2 payload_text=$3
  local payload
  payload=$(cast from-utf8 "$payload_text")
  local tx_receipt
  tx_receipt=$(cast send "$ROUTER" \
    "sendMessage(uint64,address,bytes,address[],uint8,uint256[])" \
    "$dst_chain" "$ROUTER" "$payload" "[$ADAPTER_0,$ADAPTER_1]" 2 "[0,0]" \
    --value 0 --private-key "$USER_PK" --rpc-url "$src_rpc" --json)
  echo "$tx_receipt" | jq -r --arg topic "$MESSAGE_SENT_TOPIC" \
    '[.logs[] | select(.topics[0] == $topic)][0].topics[1]'
}

# ---------------------------------------------------------------------------
# Scenario A: hub-spoke quorum send A -> C, 2-of-3 multisig ack
# ---------------------------------------------------------------------------
echo "[e2e] === Scenario A: quorum send ${CHAIN_IDS[0]} -> ${CHAIN_IDS[2]} via bridges 0+1 (threshold 2) ==="
MSG_A=$(send_quorum_message "${RPCS[0]}" "${CHAIN_IDS[2]}" "hello quorum A->C")
echo "[e2e] Scenario A messageId: $MSG_A"

TIMEOUT=90
ELAPSED=0
DELIVERED_LOGGED=false
while true; do
  mine_all

  COUNT_C=$(cast call "$ROUTER" "deliveryCountOf(bytes32)(uint8)" "$MSG_A" --rpc-url "${RPCS[2]}" 2>/dev/null | tr -d '[:space:]' || echo "0")
  STATUS_C=$(cast call "$ROUTER" "statusOf(bytes32)(uint8)" "$MSG_A" --rpc-url "${RPCS[2]}" 2>/dev/null | tr -d '[:space:]' || echo "0")
  STATUS_A=$(cast call "$ROUTER" "statusOf(bytes32)(uint8)" "$MSG_A" --rpc-url "${RPCS[0]}" 2>/dev/null | tr -d '[:space:]' || echo "0")

  if [ "$STATUS_C" -ge 2 ] && [ "$DELIVERED_LOGGED" = false ]; then
    echo "[e2e] Scenario A: delivered on chain ${CHAIN_IDS[2]} with $COUNT_C bridge votes"
    if [ "$COUNT_C" -lt 2 ]; then
      echo "[e2e] ERROR: executed with fewer than 2 delivery votes!"
      exit 1
    fi
    DELIVERED_LOGGED=true
  fi

  if [ "$STATUS_A" -eq 3 ]; then
    echo "[e2e] Scenario A SUCCESS: quorum delivery + 2-of-3 multisig acknowledgment complete."
    break
  fi

  if [ $ELAPSED -ge $TIMEOUT ]; then
    echo "[e2e] ERROR: Scenario A timed out (statusA=$STATUS_A statusC=$STATUS_C votes=$COUNT_C)"
    dump_logs
    exit 1
  fi
  sleep 1
  ELAPSED=$((ELAPSED + 1))
done

# ---------------------------------------------------------------------------
# Scenario B: kill bridge 1, keeper auto-retries via bridge 2 to fulfill quorum
# ---------------------------------------------------------------------------
echo "[e2e] === Scenario B: failover ${CHAIN_IDS[0]} -> ${CHAIN_IDS[1]}, bridge 1 down ==="
echo "[e2e] Killing bridge 1..."
kill "${BRIDGE_PIDS[1]}" 2>/dev/null || true

MSG_B=$(send_quorum_message "${RPCS[0]}" "${CHAIN_IDS[1]}" "failover payload A->B")
echo "[e2e] Scenario B messageId: $MSG_B"

TIMEOUT=120
ELAPSED=0
STALL_LOGGED=false
RETRY_LOGGED=false
while true; do
  mine_all

  COUNT_B=$(cast call "$ROUTER" "deliveryCountOf(bytes32)(uint8)" "$MSG_B" --rpc-url "${RPCS[1]}" 2>/dev/null | tr -d '[:space:]' || echo "0")
  STATUS_B=$(cast call "$ROUTER" "statusOf(bytes32)(uint8)" "$MSG_B" --rpc-url "${RPCS[1]}" 2>/dev/null | tr -d '[:space:]' || echo "0")
  STATUS_A=$(cast call "$ROUTER" "statusOf(bytes32)(uint8)" "$MSG_B" --rpc-url "${RPCS[0]}" 2>/dev/null | tr -d '[:space:]' || echo "0")

  if [ "$COUNT_B" -eq 1 ] && [ "$STALL_LOGGED" = false ]; then
    echo "[e2e] Scenario B: delivery stalled at 1/2 votes (bridge 1 is down), waiting for keeper retry..."
    STALL_LOGGED=true
  fi

  if [ "$RETRY_LOGGED" = false ]; then
    RETRIES=$(cast logs --rpc-url "${RPCS[0]}" --address "$ROUTER" "MessageRetried(bytes32,address)" --from-block 1 2>/dev/null | grep -c "blockNumber" || true)
    if [ "${RETRIES:-0}" -ge 1 ]; then
      echo "[e2e] Scenario B: keeper submitted MessageRetried on source chain."
      RETRY_LOGGED=true
    fi
  fi

  if [ "$STATUS_A" -eq 3 ]; then
    if [ "$STALL_LOGGED" = false ] || [ "$RETRY_LOGGED" = false ]; then
      echo "[e2e] ERROR: acknowledged without observing stall + retry (stall=$STALL_LOGGED retry=$RETRY_LOGGED)"
      exit 1
    fi
    if [ "$COUNT_B" -lt 2 ] || [ "$STATUS_B" -lt 2 ]; then
      echo "[e2e] ERROR: acknowledged but destination state inconsistent (votes=$COUNT_B status=$STATUS_B)"
      exit 1
    fi
    echo "[e2e] Scenario B SUCCESS: bridge failure -> keeper auto-retry via bridge 2 -> quorum -> Acknowledged."
    break
  fi

  if [ $ELAPSED -ge $TIMEOUT ]; then
    echo "[e2e] ERROR: Scenario B timed out (statusA=$STATUS_A statusB=$STATUS_B votes=$COUNT_B retryLogged=$RETRY_LOGGED)"
    dump_logs
    exit 1
  fi
  sleep 1
  ELAPSED=$((ELAPSED + 1))
done

echo "[e2e] SUCCESS: all scenarios passed."
exit 0
