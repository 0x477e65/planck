#!/usr/bin/env bash
# ==============================================================
# Quantus Sync Watchdog — Sieć PLANCK
# Monitoruje postęp bloków w node.log.
# Jeśli blok nie zmieni się przez 2h (12 × 10 min), resetuje węzeł.
# ==============================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/var/lib/quantus/node.log"
BASE_PATH="/var/lib/quantus"
NODE_SCRIPT="$SCRIPT_DIR/node-planck.sh"
INTERVAL=600    # 10 minut
MAX_STUCK=12    # 12 × 10min = 2 godziny

LAST_BLOCK=""
STUCK_COUNT=0

say() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"; }

say "============================================"
say " Quantus Watchdog — sieć PLANCK            "
say "============================================"
say "ℹ️  Monitorowany log : $LOG_FILE"
say "ℹ️  Node script      : $NODE_SCRIPT"
say "ℹ️  Interwał         : ${INTERVAL}s (co 10 min)"
say "ℹ️  Próg resetu      : ${MAX_STUCK} próby = 2 godziny"
say "============================================"

# -------- WALIDACJA --------
if [[ ! -f "$NODE_SCRIPT" ]]; then
    echo "❌ Brak skryptu node: $NODE_SCRIPT" >&2
    exit 1
fi

# -------- GŁÓWNA PĘTLA --------
while true; do
    sleep $INTERVAL

    # Pobierz numer ostatniego zaimportowanego bloku
    if [[ ! -f "$LOG_FILE" ]]; then
        say "⚠️  Plik logu nie istnieje: $LOG_FILE — czekam..."
        continue
    fi

    CURRENT_BLOCK="$(tail -n 500 "$LOG_FILE" 2>/dev/null | grep -oE "Imported #[0-9]+" | tail -n 1 | awk -F'#' '{print $2}')"

    if [[ -z "$CURRENT_BLOCK" ]]; then
        say "⚠️  Nie znaleziono numeru bloku w logu. Node może jeszcze się synchronizować..."
        continue
    fi

    if [[ "$CURRENT_BLOCK" == "$LAST_BLOCK" ]]; then
        ((STUCK_COUNT++))
        say "⚠️  Blok #$CURRENT_BLOCK bez zmian (Próba: $STUCK_COUNT/$MAX_STUCK)"
    else
        STUCK_COUNT=0
        LAST_BLOCK="$CURRENT_BLOCK"
        say "✅ Postęp: blok #$CURRENT_BLOCK"
    fi

    # Trigger resetu
    if [[ $STUCK_COUNT -ge $MAX_STUCK ]]; then
        say "🚨 KRYTYCZNY: Węzeł utknął na bloku #$LAST_BLOCK przez 2 godziny — RESTARTUJĘ!"

        # 1. Zatrzymaj sesję node
        tmux kill-session -t quantus-node 2>/dev/null && say "✅ Sesja quantus-node zatrzymana."

        # 2. Wyczyść bazę danych sieci Planck
        say "🧹 Czyszczenie bazy danych Planck..."
        say "🧹 Usuwam bazę danych Planck bezpośrednio..."
        rm -rf "${BASE_PATH}/chains/planck/db" 2>/dev/null && \
            say "✅ Baza danych usunięta: ${BASE_PATH}/chains/planck/db" || \
            say "⚠️  Nie można usunąć bazy — spróbuję mimo to zrestartować."

        # 3. Uruchom node ponownie
        say "🔄 Uruchamiam node-planck.sh..."
        nohup sudo bash "$NODE_SCRIPT" >/dev/null 2>&1 &

        # Reset zmiennych
        STUCK_COUNT=0
        LAST_BLOCK=""
        say "ℹ️  Czekam 30s na start węzła..."
        sleep 30
        say "🟢 Watchdog wznowił monitorowanie."
    fi
done
