#!/usr/bin/env bash
# ==============================================================
# Quantus Node Autostart — Sieć PLANCK
# Uruchamia node w tmux z automatycznym restartem i logowaniem.
# inner_hash pobiera z /root/keys_planck.txt
# ==============================================================

unset TMUX
set -euo pipefail

# -------- KONFIGURACJA --------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEYS_FILE="/root/keys_planck.txt"
BASE_PATH="/var/lib/quantus"
LOG_FILE="$BASE_PATH/node.log"
NODE_KEY="$HOME/.quantus/node_key.p2p"

# Pobierz nazwę węzła ze starego skryptu (jeśli istnieje), fallback na GigaChad
NODENAME="$(grep -m1 '^NODENAME=' "$SCRIPT_DIR/../node.sh" 2>/dev/null | cut -d'"' -f2 || true)"
[[ -z "$NODENAME" ]] && NODENAME="GigaChad"

MINER_PORT=9833
# --------------------------------

say() { echo -e "\e[1m[$(date '+%H:%M:%S')] $1\e[0m"; }

say "============================================"
say " Quantus Node — sieć PLANCK                "
say "============================================"
say "ℹ️  Nazwa węzła : $NODENAME"
say "ℹ️  Base path   : $BASE_PATH"
say "ℹ️  Log         : $LOG_FILE"
say "ℹ️  Node key    : $NODE_KEY"

# -------- WALIDACJA --------
if [[ ! -f "$KEYS_FILE" ]]; then
    echo "❌ Brak pliku $KEYS_FILE" >&2
    echo "   Uruchom najpierw generację kluczy:" >&2
    echo "   quantus-node key quantus --scheme wormhole --words \"TWOJ SEED\" > $KEYS_FILE" >&2
    exit 1
fi

if [[ ! -f "$NODE_KEY" ]]; then
    echo "❌ Brak klucza P2P: $NODE_KEY" >&2
    echo "   Wygeneruj: quantus-node key generate-node-key --file $NODE_KEY" >&2
    exit 1
fi

if ! command -v quantus-node &>/dev/null; then
    echo "❌ Brak binarki quantus-node w PATH" >&2
    exit 1
fi

# -------- ODCZYT INNER_HASH --------
INNER_HASH="$(grep -m1 "^Inner Hash:" "$KEYS_FILE" | awk '{print $NF}' | tr -d '[:space:]')"

if [[ -z "$INNER_HASH" ]]; then
    echo "❌ Nie znaleziono inner_hash w $KEYS_FILE" >&2
    exit 1
fi

say "🔑 inner_hash  : $INNER_HASH"

# -------- PRZYGOTOWANIE --------
mkdir -p "$BASE_PATH"
touch "$LOG_FILE"

say "⏹️  Zatrzymuję poprzednią sesję node (jeśli istnieje)..."
tmux kill-session -t quantus-node 2>/dev/null && say "  ✅ Poprzednia sesja zatrzymana." || say "  ℹ️  Brak aktywnej sesji."

# -------- KOMENDA STARTOWA --------
NODE_CMD=$(cat <<EOFCMD
echo "[\$(date -Is)] ▶️  Start quantus-node PLANCK (name: ${NODENAME})" | tee -a ${LOG_FILE}
/usr/local/bin/quantus-node \\
  --validator \\
  --chain planck \\
  --base-path "${BASE_PATH}" \\
  --node-key-file "${NODE_KEY}" \\
  --rewards-inner-hash "${INNER_HASH}" \\
  --miner-listen-port ${MINER_PORT} \\
  --max-blocks-per-request 64 \\
  --sync full \\
  --name "${NODENAME}" \\
  --rpc-methods=Safe \\
  --rpc-cors=none \\
  --out-peers 50 \\
  --in-peers 100 \\
  --allow-private-ip \\
  2>&1 | tee -a "${LOG_FILE}"
code=\${PIPESTATUS[0]}
echo "[\$(date -Is)] ⛔ quantus-node exited (code=\$code) — restart za 5s..." | tee -a "${LOG_FILE}"
sleep 5
EOFCMD
)

# -------- URUCHOMIENIE W TMUX --------
say "🚀 Uruchamiam quantus-node (Planck) w tmux..."
tmux new-session -d -s quantus-node "bash -lc '
  while true; do
    $NODE_CMD
  done
'"

say "✅ quantus-node (Planck) uruchomiony!"
say ""
say "  Nazwa sesji : quantus-node"
say "  Sieć        : planck"
say "  Miner port  : $MINER_PORT (QUIC)"
say "  Log         : $LOG_FILE"
say ""
say "  Podgląd   : sudo tmux attach -t quantus-node"
say "  Wyjście   : Ctrl+B, następnie D"
say "  Statusy   : sudo grep 'Imported' $LOG_FILE | tail -5"
