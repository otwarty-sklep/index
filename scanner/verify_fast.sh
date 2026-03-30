#!/bin/bash
# =============================================================================
# otwarty-sklep/index — VERIFY FAST
# Sprawdza HTTP status domen równolegle (xargs -P)
# Wyniki zbiera do batch SQL → jeden zapis do Turso
#
# Użycie: bash scanner/verify_fast.sh [limit] [parallel]
# Przykład: bash scanner/verify_fast.sh 1000 20
# =============================================================================

DB="otwarty-sklep-index"
LIMIT="${1:-500}"
PARALLEL="${2:-10}"
RESULTS_DIR="/tmp/otwarty-sklep-verify"
BATCH_FILE="/tmp/otwarty-sklep-verify-batch.sql"

rm -rf "$RESULTS_DIR"
mkdir -p "$RESULTS_DIR"

echo "=== VERIFY FAST ==="
echo "  Limit: $LIMIT domen"
echo "  Parallel: $PARALLEL"

# 1. Pobierz domeny do sprawdzenia (jeden shell call)
echo "  Pobieram domeny z Turso..."
turso db shell "$DB" "SELECT domain FROM shops WHERE scan_status = 'pending' LIMIT $LIMIT;" 2>/dev/null \
    | grep -v '^DOMAIN' \
    | sed 's/[[:space:]]*$//' \
    | grep '.' \
    > "$RESULTS_DIR/domains.txt"

TOTAL=$(wc -l < "$RESULTS_DIR/domains.txt")
echo "  Pobrano: $TOTAL domen"
echo ""

[ "$TOTAL" -eq 0 ] && { echo "  Brak pending."; exit 0; }

# 2. Funkcja sprawdzająca jedną domenę
check_domain() {
    local domain="$1"
    local ua="Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"

    local status
    status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 8 \
        -H "User-Agent: $ua" "https://$domain" 2>/dev/null)

    if [ "$status" = "000" ] || [ "$status" = "0" ]; then
        status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 8 \
            -H "User-Agent: $ua" "http://$domain" 2>/dev/null)
    fi

    if [ "$status" = "200" ] || [ "$status" = "301" ] || [ "$status" = "302" ]; then
        echo "active" > "$RESULTS_DIR/$domain"
    else
        echo "dead" > "$RESULTS_DIR/$domain"
    fi
}
export -f check_domain
export RESULTS_DIR

# 3. Sprawdzaj równolegle
echo "  Sprawdzam HTTP (${PARALLEL} równolegle)..."
cat "$RESULTS_DIR/domains.txt" | xargs -P "$PARALLEL" -I {} bash -c 'check_domain "$@"' _ {}

# 4. Zbierz wyniki → batch SQL
echo "  Generuję batch SQL..."
echo "BEGIN;" > "$BATCH_FILE"

alive=0
dead=0

while read -r domain; do
    [ -z "$domain" ] && continue
    result_file="$RESULTS_DIR/$domain"

    if [ -f "$result_file" ]; then
        result=$(cat "$result_file")
        esc_domain=$(echo "$domain" | sed "s/'/''/g")
        echo "UPDATE shops SET scan_status='$result', last_scan=datetime('now') WHERE domain='$esc_domain';" >> "$BATCH_FILE"

        if [ "$result" = "active" ]; then
            alive=$((alive + 1))
        else
            dead=$((dead + 1))
        fi
    fi
done < "$RESULTS_DIR/domains.txt"

echo "COMMIT;" >> "$BATCH_FILE"

# 5. Jeden zapis do Turso
echo "  Zapisuję do Turso (1 batch)..."
turso db shell "$DB" < "$BATCH_FILE" 2>/dev/null

# 6. Podsumowanie
echo ""
echo "=== Gotowe ==="
echo "  Active: $alive"
echo "  Dead: $dead"
echo "  Sprawdzonych: $((alive + dead)) z $TOTAL"

pending=$(turso db shell "$DB" "SELECT COUNT(*) FROM shops WHERE scan_status='pending';" 2>/dev/null | grep -o '[0-9]*' | tail -1)
active_total=$(turso db shell "$DB" "SELECT COUNT(*) FROM shops WHERE scan_status='active';" 2>/dev/null | grep -o '[0-9]*' | tail -1)
echo "  Pending: $pending"
echo "  Active total: $active_total"

# Cleanup
rm -rf "$RESULTS_DIR"
