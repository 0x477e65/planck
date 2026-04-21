#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════
# Quantus: Migracja na testnet PLANCK
# Ubuntu 22.04 / 24.04 (x86_64). Uruchamiaj jako root.
#
# Co robi ten skrypt:
#   1)  Aktualizacja systemu Ubuntu
#   2)  Wykrycie użytkownika + backup Dirac
#   3)  Zatrzymanie starych usług
#   4)  Pobranie binariów: node v0.6.3 + miner v3.0.1
#   5)  Generacja / zachowanie klucza P2P
#   6)  Interaktywna generacja kluczy Wormhole (stary lub nowy seed)
#   7)  Wyświetlenie i backup kluczy
#   8)  Weryfikacja instalacji
#   9)  Podsumowanie
# ══════════════════════════════════════════════════════════════════
set -euo pipefail

# ────────────────────────────────────────────────────────────────
# KONFIGURACJA
# ────────────────────────────────────────────────────────────────
NODE_VERSION="v0.6.4-phase-alignment"
MINER_VERSION="v3.0.1"

NODE_URL="https://github.com/Quantus-Network/chain/releases/download/${NODE_VERSION}/quantus-node-${NODE_VERSION}-x86_64-unknown-linux-gnu.tar.gz"
MINER_URL="https://github.com/Quantus-Network/quantus-miner/releases/download/${MINER_VERSION}/quantus-miner-linux-x86_64"

NODE_BIN="/usr/local/bin/quantus-node"
MINER_BIN="/usr/local/bin/quantus-miner"

BASE_PATH="/var/lib/quantus"
NODE_KEY="$HOME/.quantus/node_key.p2p"
KEYS_FILE="/root/keys_planck.txt"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Nazwa węzła — pobierz ze starego node.sh jeśli istnieje
NODENAME="$(grep -m1 '^NODENAME=' "$SCRIPT_DIR/../node.sh" 2>/dev/null | cut -d'"' -f2 || true)"
[[ -z "$NODENAME" ]] && NODENAME="GigaChad"

TS="$(date -u +"%Y%m%d-%H%M%S")"
MIGRATION_LOG="/root/planck-migration-${TS}.log"

# ────────────────────────────────────────────────────────────────
# LOGOWANIE DO PLIKU (tee: terminal + plik jednocześnie)
# ────────────────────────────────────────────────────────────────
# Wszystko co idzie na stdout i stderr trafia też do pliku logu.
# Wejście użytkownika (read) NIE jest logowane — to normalne.
exec > >(tee -a "$MIGRATION_LOG") 2>&1
echo "📋 Log migracji: $MIGRATION_LOG"
echo "   (zapisywany na bieżąco — możesz go podejrzeć w trakcie lub po)"
echo ""

# ────────────────────────────────────────────────────────────────
# FUNKCJE POMOCNICZE
# ────────────────────────────────────────────────────────────────
RED='\e[31m'; GREEN='\e[32m'; YELLOW='\e[33m'; CYAN='\e[36m'; BOLD='\e[1m'; RESET='\e[0m'

say()    { echo -e "${BOLD}$1${RESET}"; }
ok()     { echo -e "  ${GREEN}✅ $1${RESET}"; }
info()   { echo -e "  ${CYAN}ℹ️  $1${RESET}"; }
warn()   { echo -e "  ${YELLOW}⚠️  $1${RESET}"; }
err()    { echo -e "  ${RED}❌ $1${RESET}" >&2; }
divider(){ echo -e "${CYAN}────────────────────────────────────────────────────────${RESET}"; }
header() {
    echo ""
    echo -e "${BOLD}${CYAN}══════════════════════════════════════════════════════════${RESET}"
    echo -e "${BOLD}${CYAN}  $1${RESET}"
    echo -e "${BOLD}${CYAN}══════════════════════════════════════════════════════════${RESET}"
}

# ────────────────────────────────────────────────────────────────
# KROK 0 — Sprawdzenie wymagań
# ────────────────────────────────────────────────────────────────
header "QUANTUS — MIGRACJA NA SIEĆ PLANCK"
echo ""
info "Wersja node    : ${NODE_VERSION}"
info "Wersja miner   : ${MINER_VERSION}"
info "Nazwa węzła    : ${NODENAME}"
info "Klucze (docelowo) : ${KEYS_FILE}"
info "Data/czas UTC  : ${TS}"
echo ""

# Sprawdź root
if [[ $EUID -ne 0 ]]; then
    err "Uruchom skrypt jako root: sudo bash $0"
    exit 1
fi
ok "Uruchomiono jako root."

# Sprawdź architekturę
ARCH="$(uname -m)"
if [[ "$ARCH" != "x86_64" ]]; then
    err "Ten skrypt obsługuje tylko x86_64. Wykryto: $ARCH"
    exit 1
fi
ok "Architektura: $ARCH"

# Sprawdź wersję GLIBC — binarki node v0.6.x wymagają GLIBC ≥ 2.38 (Ubuntu 24.04+)
GLIBC_VER="$(ldd --version 2>/dev/null | awk 'NR==1{print $NF}')"
GLIBC_MAJOR="$(echo "$GLIBC_VER" | cut -d. -f1)"
GLIBC_MINOR="$(echo "$GLIBC_VER" | cut -d. -f2)"
if [[ "$GLIBC_MAJOR" -lt 2 ]] || [[ "$GLIBC_MAJOR" -eq 2 && "$GLIBC_MINOR" -lt 38 ]]; then
    echo ""
    err "GLIBC $GLIBC_VER — za stara! Binarka node wymaga GLIBC ≥ 2.38"
    err "Ubuntu 22.04 ma GLIBC 2.35 — wymagane Ubuntu 24.04 LTS"
    echo ""
    echo -e "  ${YELLOW}Rozwiązania:${RESET}"
    echo -e "  ${YELLOW}1) Zaktualizuj system do Ubuntu 24.04:${RESET}"
    echo -e "     ${CYAN}sudo do-release-upgrade${RESET}"
    echo -e "  ${YELLOW}2) Zrób świeżą instalację Ubuntu 24.04 (zalecane dla serwera)${RESET}"
    echo ""
    exit 1
fi
ok "GLIBC: $GLIBC_VER (wymagane ≥ 2.38) ✓"

# Wykryj rzeczywistego użytkownika (przy sudo)
REAL_USER="$(logname 2>/dev/null || echo "${SUDO_USER:-$USER}")"
if [[ "$REAL_USER" == "root" ]]; then
    # Jeśli zalogowany bezpośrednio jako root, spróbuj znaleźć człowieka
    REAL_USER="$(getent passwd 1000 | cut -d: -f1 2>/dev/null || echo "root")"
fi
REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6 2>/dev/null || echo "/root")"
info "Rzeczywisty użytkownik: ${REAL_USER} (home: ${REAL_HOME})"

# Wykryj folder pobierania (Pobrane / Downloads)
if [[ -d "$REAL_HOME/Pobrane" ]]; then
    DOWNLOADS="$REAL_HOME/Pobrane"
elif [[ -d "$REAL_HOME/Downloads" ]]; then
    DOWNLOADS="$REAL_HOME/Downloads"
else
    DOWNLOADS="$REAL_HOME/Pobrane"
    mkdir -p "$DOWNLOADS"
fi
BACKUP_DIR="$DOWNLOADS/Backup_dirac/backup-${TS}"
info "Folder backupu : ${BACKUP_DIR}"

umask 077
mkdir -p "$BASE_PATH" "$BACKUP_DIR"

echo ""
say "Gotowy do startu. Kontynuować? [t/n]"
read -r -p "  → " CONFIRM
[[ "$CONFIRM" != "t" && "$CONFIRM" != "T" ]] && { say "Przerwano przez użytkownika."; exit 0; }

# ────────────────────────────────────────────────────────────────
# KROK 1 — Aktualizacja systemu Ubuntu
# ────────────────────────────────────────────────────────────────
header "[1/8] AKTUALIZACJA SYSTEMU UBUNTU"

say "Aktualizuję listę pakietów..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y 2>&1 | tail -3
ok "Lista pakietów zaktualizowana."

say "Aktualizuję zainstalowane pakiety..."
apt-get upgrade -y 2>&1 | tail -5
ok "Pakiety zaktualizowane."

say "Instaluję zależności..."
apt-get install -y --no-install-recommends \
    tmux curl wget jq unzip ca-certificates xxd 2>&1 | tail -3
ok "Zależności zainstalowane: tmux, curl, wget, jq, unzip, ca-certificates."

# ────────────────────────────────────────────────────────────────
# KROK 2 — Backup danych Dirac
# ────────────────────────────────────────────────────────────────
header "[2/8] BACKUP DANYCH DIRAC"
info "Zapisuję backup do: ${BACKUP_DIR}"

BACKUP_OK=0

# Dane łańcucha Dirac
if [[ -d "$BASE_PATH/chains/dirac" ]]; then
    say "Kopiuję dane łańcucha Dirac (może chwilę potrwać)..."
    cp -a "$BASE_PATH/chains/dirac" "$BACKUP_DIR/" 2>/dev/null && ok "Dane łańcucha Dirac — skopiowane." || warn "Nie udało się skopiować danych łańcucha."
    BACKUP_OK=1
else
    info "Brak danych łańcucha Dirac w $BASE_PATH/chains/dirac — pominięto."
fi

# Klucze Dirac
for KFILE in /root/keys-dirac.txt /root/chain/dirac.raw.json; do
    if [[ -f "$KFILE" ]]; then
        cp -a "$KFILE" "$BACKUP_DIR/" 2>/dev/null && ok "Skopiowano: $KFILE" || warn "Nie udało się: $KFILE"
        BACKUP_OK=1
    fi
done

# Stary klucz P2P
if [[ -f "$NODE_KEY" ]]; then
    cp -a "$NODE_KEY" "$BACKUP_DIR/node_key_dirac_backup.p2p" 2>/dev/null && ok "Skopiowano stary klucz P2P."
fi

if [[ $BACKUP_OK -eq 1 ]]; then
    chown -R "$REAL_USER:$REAL_USER" "$DOWNLOADS/Backup_dirac" 2>/dev/null || true
    ok "Backup zakończony: $BACKUP_DIR"
else
    info "Brak danych do backupu — prawdopodobnie czysta instalacja."
fi

# ────────────────────────────────────────────────────────────────
# KROK 3 — Zatrzymanie starych usług
# ────────────────────────────────────────────────────────────────
header "[3/8] ZATRZYMANIE STARYCH USŁUG"

for SESSION in quantus-node quantus-miner quantus-watchdog; do
    if tmux has-session -t "$SESSION" 2>/dev/null; then
        tmux kill-session -t "$SESSION" && ok "Zatrzymano sesję tmux: $SESSION"
    else
        info "Sesja $SESSION nie była aktywna."
    fi
done

pkill -15 -x quantus-node  2>/dev/null && ok "Zabito proces quantus-node."  || true
pkill -15 -x quantus-miner 2>/dev/null && ok "Zabito proces quantus-miner." || true
sleep 1
ok "Stare usługi zatrzymane."

# ────────────────────────────────────────────────────────────────
# KROK 4 — Pobranie nowych binariów
# ────────────────────────────────────────────────────────────────
header "[4/8] POBIERANIE BINARÓW PLANCK"
info "Node  : $NODE_URL"
info "Miner : $MINER_URL"
divider

cd /tmp

# --- quantus-node ---
say "⬇️  Pobieram quantus-node ${NODE_VERSION}..."
if wget -q --show-progress -O "quantus-node-${NODE_VERSION}.tar.gz" "$NODE_URL"; then
    ok "Pobrano archiwum node."
else
    err "Błąd pobierania node! Sprawdź połączenie z internetem."
    err "URL: $NODE_URL"
    exit 1
fi

say "Rozpakowuję archiwum node..."
tar -xzf "quantus-node-${NODE_VERSION}.tar.gz"
chmod +x quantus-node
install -m 0755 quantus-node "$NODE_BIN"
rm -f "quantus-node-${NODE_VERSION}.tar.gz" quantus-node

# Sprawdź czy binarka faktycznie działa (nie tylko istnieje)
say "Testuję binarkę node..."
NODE_VER_OUT="$("$NODE_BIN" --version 2>&1 || true)"
if echo "$NODE_VER_OUT" | grep -qi "glibc\|not found\|error"; then
    err "quantus-node nie działa po instalacji!"
    err "$NODE_VER_OUT"
    err "Sprawdź wersję GLIBC: ldd --version"
    exit 1
fi
ok "quantus-node zainstalowany: $(echo "$NODE_VER_OUT" | head -1)"

# --- quantus-miner ---
say "⬇️  Pobieram quantus-miner ${MINER_VERSION}..."
if wget -q --show-progress -O quantus-miner "$MINER_URL"; then
    ok "Pobrano binarkę miner."
else
    err "Błąd pobierania miner! Sprawdź połączenie z internetem."
    err "URL: $MINER_URL"
    exit 1
fi

chmod +x quantus-miner
install -m 0755 quantus-miner "$MINER_BIN"
rm -f quantus-miner
ok "quantus-miner zainstalowany: $("$MINER_BIN" --version 2>&1 | head -1)"

# ────────────────────────────────────────────────────────────────
# KROK 5 — Klucz P2P węzła
# ────────────────────────────────────────────────────────────────
header "[5/8] KLUCZ P2P WĘZŁA"

mkdir -p "$HOME/.quantus"
chmod 700 "$HOME/.quantus"

if [[ -f "$NODE_KEY" ]]; then
    info "Klucz P2P już istnieje — zachowuję: $NODE_KEY"
    ok "Klucz P2P: zachowany (Peer ID bez zmian)."
else
    say "Klucz P2P nie istnieje — generuję nowy..."
    "$NODE_BIN" key generate-node-key --file "$NODE_KEY"
    chmod 600 "$NODE_KEY"
    if [[ ! -f "$NODE_KEY" ]]; then
        err "Plik klucza P2P nie powstał: $NODE_KEY"
        exit 1
    fi
    ok "Klucz P2P wygenerowany: $NODE_KEY"
fi

# Backup klucza P2P
cp -a "$NODE_KEY" "$BACKUP_DIR/node_key_planck_${TS}.p2p" 2>/dev/null && \
    ok "Backup klucza P2P zapisany do: $BACKUP_DIR"

# ────────────────────────────────────────────────────────────────
# KROK 6 — Generacja kluczy Wormhole (INTERAKTYWNA)
# ────────────────────────────────────────────────────────────────
header "[6/8] KLUCZE WORMHOLE — NAGRODY ZA KOPANIE"

echo ""
echo -e "${BOLD}  Sieć Planck wymaga adresów Wormhole (ZK circuit).${RESET}"
echo -e "  ${YELLOW}Użyj tego samego seed phrase co w Dirac/Heisenberg${RESET}"
echo -e "  ${YELLOW}— zachowasz całą historię kopania w aplikacji mobilnej!${RESET}"
echo ""

# ── Pokaż stary adres Dirac — pomaga zidentyfikować właściwy seed na wielu maszynach ──
OLD_DIRAC_ADDR=""
for OLD_KEYS in "/root/keys-dirac.txt" "$HOME/keys-dirac.txt"; do
    if [[ -f "$OLD_KEYS" ]]; then
        OLD_DIRAC_ADDR="$(grep -m1 -E "^\s*Address:\s*q" "$OLD_KEYS" \
            | awk '{print $NF}' | tr -d '[:space:]')"
        [[ -n "$OLD_DIRAC_ADDR" ]] && break
    fi
done

divider
if [[ -n "$OLD_DIRAC_ADDR" ]]; then
    echo ""
    echo -e "  ${BOLD}📮 Adres tej maszyny z sieci Dirac:${RESET}"
    echo -e "  ${CYAN}${OLD_DIRAC_ADDR}${RESET}"
    echo ""
    echo -e "  Wpisz seed phrase powiązany z POWYŻSZYM adresem."
else
    echo ""
    echo -e "  ${YELLOW}⚠️  Nie znaleziono pliku keys-dirac.txt — adres Dirac nieznany.${RESET}"
    echo -e "  Podaj seed phrase z mobilnego portfela lub z poprzedniej konfiguracji."
fi
divider
echo ""

# Wpisanie seed phrase
say "  Wpisz swój seed phrase (12 lub 24 słowa, oddzielone spacją):"
echo ""
echo -e "  ${YELLOW}Uwaga: słowa będą widoczne podczas wpisywania${RESET}"
echo -e "  ${YELLOW}       Zadbaj o prywatność ekranu.${RESET}"
echo ""
echo -e "  (Zostaw puste i wciśnij ENTER tylko jeśli NIE masz seed phrase"
echo -e "   i chcesz wygenerować NOWY — nie zalecane jeśli kopałeś wcześniej)"
echo ""
read -r -p "  Seed phrase: " SEED_WORDS
echo ""

if [[ -z "$SEED_WORDS" ]]; then
    warn "Nie podano seed phrase — generuję NOWY."
    info "Jeśli kopałeś wcześniej na Dirac/Heisenberg, Quantus NIE powiąże kont."
    echo ""
    read -r -p "  Potwierdzam — wygeneruj nowy seed [t/n]: " CONFIRM_NEW
    [[ "$CONFIRM_NEW" != "t" && "$CONFIRM_NEW" != "T" ]] && { say "Przerwano — uruchom skrypt ponownie i podaj seed phrase."; exit 1; }
    SEED_SOURCE="nowy (wygenerowany automatycznie)"
else
    # Policz słowa
    WORD_COUNT="$(echo "$SEED_WORDS" | wc -w)"
    if [[ $WORD_COUNT -ne 12 && $WORD_COUNT -ne 24 ]]; then
        warn "Podano $WORD_COUNT słów — typowy seed to 12 lub 24 słowa."
        echo ""
        read -r -p "  Kontynuować mimo to? [t/n]: " PROCEED
        [[ "$PROCEED" != "t" && "$PROCEED" != "T" ]] && { say "Przerwano — uruchom skrypt ponownie."; exit 1; }
    fi

    # Potwierdzenie
    echo ""
    say "  Wpisany seed phrase:"
    echo -e "  ${CYAN}$SEED_WORDS${RESET}"
    echo ""
    read -r -p "  Czy seed phrase jest poprawny? [t/n]: " CONFIRM_SEED
    [[ "$CONFIRM_SEED" != "t" && "$CONFIRM_SEED" != "T" ]] && { say "Przerwano — uruchom skrypt ponownie."; exit 1; }
    SEED_SOURCE="istniejący seed (Dirac/Heisenberg)"
fi

# Generacja kluczy Wormhole
say "Generuję klucze Wormhole..."
rm -f "$KEYS_FILE"
{
    echo "==================== Quantus PLANCK Keys ===================="
    echo "Timestamp (UTC): $TS"
    echo "Seed source: $SEED_SOURCE"
    echo ""
} >> "$KEYS_FILE"

if [[ -z "$SEED_WORDS" ]]; then
    "$NODE_BIN" key quantus --scheme wormhole >> "$KEYS_FILE" 2>&1
else
    "$NODE_BIN" key quantus --scheme wormhole --words "$SEED_WORDS" >> "$KEYS_FILE" 2>&1
fi

chmod 600 "$KEYS_FILE"
ok "Klucze zapisane do: $KEYS_FILE"

# ────────────────────────────────────────────────────────────────
# KROK 7 — Wyświetlenie kluczy + backup
# ────────────────────────────────────────────────────────────────
header "[7/8] TWOJE KLUCZE PLANCK — ZAPISZ JE TERAZ"

# Odczyt wartości z pliku
WORMHOLE_ADDR="$(grep -m1 "^Address:" "$KEYS_FILE" | awk '{print $NF}' | tr -d '[:space:]')"
INNER_HASH="$(grep -m1 "^Inner Hash:" "$KEYS_FILE" | awk '{print $NF}' | tr -d '[:space:]')"
PUBLIC_KEY="$(grep -m1 "^Address hex:" "$KEYS_FILE" | awk '{print $NF}' | tr -d '[:space:]')"
SECRET_SEED="$(grep -m1 "^Secret:" "$KEYS_FILE" | awk '{print $NF}' | tr -d '[:space:]')"
SECRET_PHRASE="$(grep -m1 "^Secret phrase:" "$KEYS_FILE" | sed 's/^Secret phrase:[[:space:]]*//')"

divider
echo ""
echo -e "  ${BOLD}${RED}🔴 SECRET PHRASE (fraza seed / mnemonic)${RESET}"
echo -e "  ${RED}$SECRET_PHRASE${RESET}"
echo ""
echo -e "  ${BOLD}Najważniejsza rzecz którą posiadasz.${RESET}"
echo -e "  Z niej można odtworzyć WSZYSTKIE klucze."
echo -e "  ${YELLOW}Zapisz ją na papierze w bezpiecznym miejscu — OFFLINE.${RESET}"
divider

echo ""
echo -e "  ${BOLD}🌀 INNER HASH (preimage / wewnętrzny hash)${RESET}"
echo -e "  ${CYAN}$INNER_HASH${RESET}"
echo ""
echo -e "  Podawany jako: --rewards-inner-hash w node-planck.sh"
echo -e "  Z niego węzeł wyprowadza Twój adres Wormhole."
echo -e "  ${YELLOW}Przechowuj razem z seed phrase.${RESET}"
divider

echo ""
echo -e "  ${BOLD}📮 ADDRESS (adres Wormhole — gdzie trafiają nagrody)${RESET}"
echo -e "  ${CYAN}$WORMHOLE_ADDR${RESET}"
echo ""
echo -e "  Zaczyna się od 'qz' — to adres WORMHOLE, nie dilithium."
echo -e "  RÓŻNY od adresu w mobile wallet — to normalne (inna ścieżka HD)."
echo -e "  Mobile wallet połączy je gdy obsłuży Wormhole (update 1.3.4)."
divider

echo ""
echo -e "  ${BOLD}🔑 PUBLIC KEY (klucz publiczny)${RESET}"
echo -e "  $PUBLIC_KEY"
echo ""
echo -e "  Bezpieczny do udostępnienia — nie daje dostępu do środków."
divider

echo ""
echo -e "  ${BOLD}🔐 SECRET SEED (seed hex — skrócony format)${RESET}"
echo -e "  $SECRET_SEED"
echo ""
echo -e "  ${YELLOW}Traktuj jak hasło — nie udostępniaj!${RESET}"
divider

echo ""
echo -e "  ${BOLD}📄 Pełny zapis kluczy: ${CYAN}$KEYS_FILE${RESET}"
echo ""

# Backup kluczy do Pobrane/Backup_dirac
KEYS_BACKUP="$BACKUP_DIR/keys_planck-${TS}.txt"
cp -a "$KEYS_FILE" "$KEYS_BACKUP" 2>/dev/null && \
    ok "Backup kluczy: $KEYS_BACKUP"
chown "$REAL_USER:$REAL_USER" "$KEYS_BACKUP" 2>/dev/null || true

# Backup klucza P2P HEX (extra bezpieczeństwo)
if [[ -f "$NODE_KEY" ]]; then
    {
        echo ""
        echo "---- [KLUCZ P2P — TYLKO IDENTYFIKACJA WĘZŁA] ----"
        echo "Plik: $NODE_KEY"
        echo "HEX:"
        xxd -p "$NODE_KEY" 2>/dev/null | tr -d '\n'
        echo ""
        echo "BASE64:"
        base64 -w0 "$NODE_KEY" 2>/dev/null
        echo ""
    } >> "$KEYS_BACKUP"
    ok "Backup klucza P2P dołączony do pliku kluczy."
fi

echo ""
echo -e "  ${BOLD}${YELLOW}⚠️  ZANIM PRZEJDZIESZ DALEJ:${RESET}"
echo -e "  ${YELLOW}1. Przepisz SECRET PHRASE na papier lub zaszyfrowany nośnik${RESET}"
echo -e "  ${YELLOW}2. Skopiuj plik $KEYS_BACKUP do bezpiecznego miejsca${RESET}"
echo -e "  ${YELLOW}3. Backup jest też w: $BACKUP_DIR${RESET}"
echo ""
read -r -p "  Potwierdzam, że zapisałem klucze → Kontynuować [t/n]: " KEY_CONFIRM
[[ "$KEY_CONFIRM" != "t" && "$KEY_CONFIRM" != "T" ]] && { say "Przerwano przez użytkownika."; exit 0; }

# ────────────────────────────────────────────────────────────────
# KROK 8 — Weryfikacja
# ────────────────────────────────────────────────────────────────
header "[8/8] WERYFIKACJA INSTALACJI"

ERRORS=0

# Sprawdź binarki
say "Sprawdzam binarkę node..."
if "$NODE_BIN" --version &>/dev/null; then
    ok "quantus-node: $("$NODE_BIN" --version 2>&1 | head -1)"
else
    err "quantus-node — BŁĄD: binarka nie odpowiada!"
    ERRORS=$(( ERRORS + 1 ))
fi

say "Sprawdzam binarkę miner..."
if "$MINER_BIN" --version &>/dev/null; then
    ok "quantus-miner: $("$MINER_BIN" --version 2>&1 | head -1)"
else
    err "quantus-miner — BŁĄD: binarka nie odpowiada!"
    ERRORS=$(( ERRORS + 1 ))
fi

# Sprawdź klucz P2P
say "Sprawdzam klucz P2P..."
if [[ -f "$NODE_KEY" ]]; then
    ok "Klucz P2P: $NODE_KEY ($(wc -c < "$NODE_KEY") bajtów)"
else
    err "Brak klucza P2P: $NODE_KEY"
    ERRORS=$(( ERRORS + 1 ))
fi

# Sprawdź inner_hash
say "Sprawdzam klucze Wormhole..."
if [[ -n "$INNER_HASH" ]]; then
    ok "inner_hash: ${INNER_HASH:0:20}... (skrócony)"
    ok "address:    $WORMHOLE_ADDR"
else
    err "Brak inner_hash w $KEYS_FILE!"
    ERRORS=$(( ERRORS + 1 ))
fi

# Sprawdź skrypty
say "Sprawdzam skrypty Planck..."
for SCRIPT in node-planck.sh miner_planck.sh watchdog_planck.sh; do
    if [[ -f "$SCRIPT_DIR/$SCRIPT" ]]; then
        chmod +x "$SCRIPT_DIR/$SCRIPT"
        ok "Skrypt: $SCRIPT_DIR/$SCRIPT"
    else
        warn "Brakuje skryptu: $SCRIPT_DIR/$SCRIPT"
    fi
done

# Sprawdź backup
say "Sprawdzam backup..."
if [[ -d "$BACKUP_DIR" ]]; then
    BACKUP_SIZE="$(du -sh "$BACKUP_DIR" 2>/dev/null | cut -f1)"
    ok "Backup: $BACKUP_DIR (${BACKUP_SIZE})"
else
    warn "Folder backupu nie istnieje: $BACKUP_DIR"
fi

# Sprawdź tmux
if ! command -v tmux &>/dev/null; then
    err "Brak programu tmux — zainstaluj: apt install tmux"
    ERRORS=$(( ERRORS + 1 ))
else
    ok "tmux: $(tmux -V)"
fi

echo ""
if [[ $ERRORS -gt 0 ]]; then
    err "Weryfikacja zakończyła się z ${ERRORS} błędem/błędami!"
    err "Sprawdź powyższe komunikaty i napraw problemy przed uruchomieniem."
    exit 1
else
    ok "Weryfikacja zakończona — wszystko w porządku!"
fi

# ────────────────────────────────────────────────────────────────
# PODSUMOWANIE KOŃCOWE
# ────────────────────────────────────────────────────────────────
header "MIGRACJA NA PLANCK ZAKOŃCZONA!"
echo ""
echo -e "  ${BOLD}Zainstalowane binarki:${RESET}"
echo -e "  Node    : $NODE_BIN  (${NODE_VERSION})"
echo -e "  Miner   : $MINER_BIN  (${MINER_VERSION})"
echo ""
echo -e "  ${BOLD}Klucze:${RESET}"
echo -e "  Plik kluczy  : $KEYS_FILE"
echo -e "  Backup kluczy: $KEYS_BACKUP"
echo -e "  Klucz P2P    : $NODE_KEY"
echo ""
echo -e "  ${BOLD}Ważne wartości:${RESET}"
echo -e "  inner_hash   : ${YELLOW}$INNER_HASH${RESET}"
echo -e "  address      : ${CYAN}$WORMHOLE_ADDR${RESET}"
echo ""
echo -e "  ${BOLD}Backup:${RESET}"
echo -e "  $BACKUP_DIR"
echo ""
divider
echo ""
echo -e "  ${BOLD}${GREEN}NASTĘPNE KROKI — uruchomienie sieci Planck:${RESET}"
echo ""
echo -e "  ${BOLD}1. Uruchom węzeł:${RESET}"
echo -e "     ${CYAN}sudo bash $SCRIPT_DIR/node-planck.sh${RESET}"
echo ""
echo -e "  ${BOLD}2. Poczekaj na synchronizację (szukaj 'Imported #1', 'Imported #2' ...):${RESET}"
echo -e "     ${CYAN}tmux attach -t quantus-node${RESET}"
echo -e "     (wyjście: Ctrl+B, następnie D)"
echo ""
echo -e "  ${BOLD}3. Uruchom miner (CPU only):${RESET}"
echo -e "     ${CYAN}sudo bash $SCRIPT_DIR/miner_planck.sh${RESET}"
echo ""
echo -e "  ${BOLD}4. Uruchom watchdog:${RESET}"
echo -e "     ${CYAN}bash $SCRIPT_DIR/watchdog_planck.sh${RESET}"
echo ""
echo -e "  ${BOLD}Mining guide:${RESET} https://docs.quantus.com/guides/mining"
echo ""
divider
echo ""
echo -e "  ${BOLD}📋 Log tej migracji:${RESET}"
echo -e "  Plik   : ${CYAN}$MIGRATION_LOG${RESET}"
echo -e "  Backup : ${CYAN}$BACKUP_DIR/$(basename "$MIGRATION_LOG")${RESET}"
echo ""
echo -e "  Podgląd bez kolorów:"
echo -e "  ${CYAN}sed 's/\\x1b\\[[0-9;]*m//g' $MIGRATION_LOG | less${RESET}"
echo ""
divider
echo ""
echo -e "  ${BOLD}${GREEN}✅ Gotowe! Sieć PLANCK skonfigurowana pomyślnie.${RESET}"
echo ""

# Skopiuj log do folderu backup (jeśli backup był tworzony)
if [[ -d "$BACKUP_DIR" ]]; then
    cp -a "$MIGRATION_LOG" "$BACKUP_DIR/" 2>/dev/null && \
        echo "  (Log skopiowany do: $BACKUP_DIR/)" || true
    chown "$REAL_USER:$REAL_USER" "$BACKUP_DIR/$(basename "$MIGRATION_LOG")" 2>/dev/null || true
fi
