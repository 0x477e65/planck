#!/usr/bin/env bash
# ==============================================================
# Quantus Miner Autostart — Sieć PLANCK (CPU ONLY)
# Uruchamia miner w tmux z automatycznym restartem i logowaniem.
# Protokół: QUIC (v3.x) — łączy się z node przez --node-addr
# GPU wyłączone — tryb CPU only
# ==============================================================
set -euo pipefail
unset TMUX

BASE_PATH="/var/lib/quantus"
LOG_FILE="${BASE_PATH}/miner.log"
NODE_ADDR="127.0.0.1:9833"

# Automatyczne wykrywanie liczby rdzeni (zostaw 2 dla systemu)
CPU_CORES="$(nproc 2>/dev/null || echo 2)"
CPU_WORKERS=$(( CPU_CORES > 2 ? CPU_CORES - 2 : 1 ))

say() { echo -e "\e[1m[$(date '+%H:%M:%S')] $1\e[0m"; }

say "============================================"
say " Quantus Miner — sieć PLANCK (CPU ONLY)    "
say "============================================"
say "ℹ️  CPU rdzeni   : $CPU_CORES (wykryto automatycznie)"
say "ℹ️  CPU workers  : $CPU_WORKERS (zarezerwowano 2 dla systemu)"
say "ℹ️  GPU          : WYŁĄCZONE (CPU only)"
say "ℹ️  Node addr    : $NODE_ADDR"
say "ℹ️  Log          : $LOG_FILE"

# -------- WALIDACJA --------
if ! command -v quantus-miner &>/dev/null; then
    echo "❌ Brak binarki quantus-miner w PATH" >&2
    exit 1
fi

# -------- PRZYGOTOWANIE --------
mkdir -p "$BASE_PATH"
touch "$LOG_FILE"

say "⏹️  Zatrzymuję poprzednie sesje miner (jeśli istnieją)..."
tmux ls 2>/dev/null | awk -F: '/miner/ {print $1}' | xargs -r -n1 tmux kill-session -t 2>/dev/null \
    && say "  ✅ Poprzednie sesje zatrzymane." \
    || say "  ℹ️  Brak aktywnych sesji miner."

# -------- SPRAWDZENIE PORTU NODE --------
NODE_PORT="${NODE_ADDR##*:}"
if ! ss -lun 2>/dev/null | grep -q ":${NODE_PORT} " && \
   ! ss -ltn 2>/dev/null | grep -q ":${NODE_PORT} "; then
    say "⚠️  Port $NODE_PORT nie jest jeszcze otwarty — node może się jeszcze synchronizować."
    say "   Miner uruchomi się i będzie ponawiał połączenie automatycznie."
fi

# -------- URUCHOMIENIE W TMUX --------
say "🚀 Uruchamiam quantus-miner (Planck, CPU ONLY) w tmux..."

tmux new-session -d -s quantus-miner "bash -lc '
  while true; do
    echo \"[\$(date -Is)] ▶️  Start quantus-miner PLANCK (CPU: ${CPU_WORKERS} workers)\" | tee -a ${LOG_FILE}

    /usr/local/bin/quantus-miner serve \
      --node-addr ${NODE_ADDR} \
      --cpu-workers ${CPU_WORKERS} \
      --gpu-devices 0 \
      2>&1 | tee -a ${LOG_FILE}

    code=\${PIPESTATUS[0]}
    echo \"[\$(date -Is)] ⛔ quantus-miner exited (code=\$code) — restart za 5s...\" | tee -a ${LOG_FILE}
    sleep 5
  done
'"

say "✅ quantus-miner (Planck, CPU ONLY) uruchomiony!"
say ""
say "  Sesja tmux  : quantus-miner"
say "  CPU workers : $CPU_WORKERS"
say "  Log         : $LOG_FILE"
say ""
say "  Podgląd   : sudo tmux attach -t quantus-miner"
say "  Wyjście   : Ctrl+B, następnie D"
say ""
