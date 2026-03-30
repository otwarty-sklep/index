#!/bin/bash
# =============================================================================
# otwarty-sklep/index — SCAN LIGHT
# Sprawdza sitemap + feed + schema.org (HEAD/GET, równolegle)
# Bez fingerprinting platformy (to wymaga pełnego HTML)
#
# Użycie: bash scanner/scan_light.sh [limit] [parallel]
# Przykład: bash scanner/scan_light.sh 1000 15
# =============================================================================

DB="otwarty-sklep-index"
LIMIT="${1:-500}"
PARALLEL="${2:-10}"
RESULTS_DIR="/tmp/otwarty-sklep-scan"
BATCH_FILE="/tmp/otwarty-sklep-scan-batch.sql"

rm -rf "$RESULTS_DIR"
mkdir -p "$RESULTS_DIR"

echo "=== SCAN LIGHT ==="
echo "  Limit: $LIMIT | Parallel: $PARALLEL"

# 1. Pobierz active domeny (jeszcze nie skanowane)
turso db shell "$DB" "SELECT domain FROM shops WHERE scan_status = 'active' LIMIT $LIMIT;" 2>/dev/null \
    | grep -v '^DOMAIN' \
    | sed 's/[[:space:]]*$//' \
    | grep '.' \
    > "$RESULTS_DIR/domains.txt"

TOTAL=$(wc -l < "$RESULTS_DIR/domains.txt")
echo "  Pobrano: $TOTAL domen"
[ "$TOTAL" -eq 0 ] && { echo "  Brak active."; exit 0; }

# 2. Funkcja skanująca jedną domenę
scan_domain() {
    local domain="$1"
    local ua="Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"
    local sitemap="" feed="" schema=0 score=1

    # Sitemap — HEAD na /sitemap.xml
    local s_status
    s_status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 6 \
        -H "User-Agent: $ua" "https://$domain/sitemap.xml" 2>/dev/null)
    [ "$s_status" = "200" ] && sitemap="https://$domain/sitemap.xml"

    # Feed — HEAD na typowe ścieżki
    for path in /feed/products.xml /export/products.xml /products.xml /feed.xml /product-feed.xml /google-feed.xml /ceneo.xml; do
        local f_status
        f_status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 6 \
            -H "User-Agent: $ua" "https://$domain$path" 2>/dev/null)
        if [ "$f_status" = "200" ]; then
            feed="https://$domain$path"
            break
        fi
    done

    # Schema.org — GET strony głównej, szukaj schema.org w HTML
    # Pobieramy tylko pierwsze 100KB (head -c) żeby nie ściągać całego HTML
    local html
    html=$(curl -sL --max-time 8 -H "User-Agent: $ua" "https://$domain" 2>/dev/null | head -c 102400)
    if echo "$html" | grep -qi 'schema\.org.*Product\|"@type".*"Product"\|application/ld+json'; then
        schema=1
    fi

    # Score
    [ -n "$sitemap" ] && score=$((score + 3))
    [ -n "$feed" ] && score=$((score + 3))
    [ "$schema" = "1" ] && score=$((score + 2))

    # Zapisz wynik do pliku
    echo "${sitemap}|${feed}|${schema}|${score}" > "$RESULTS_DIR/$domain"
}
export -f scan_domain
export RESULTS_DIR

# 3. Skanuj równolegle
echo "  Skanowanie (${PARALLEL} równolegle)..."
cat "$RESULTS_DIR/domains.txt" | xargs -P "$PARALLEL" -I {} bash -c 'scan_domain "$@"' _ {}

# 4. Zbierz wyniki → batch SQL
echo "  Generuję batch SQL..."
echo "BEGIN;" > "$BATCH_FILE"

sitemap_count=0
feed_count=0
schema_count=0
scanned=0

while read -r domain; do
    [ -z "$domain" ] && continue
    result_file="$RESULTS_DIR/$domain"
    [ ! -f "$result_file" ] && continue

    IFS='|' read -r sitemap feed schema score < "$result_file"
    scanned=$((scanned + 1))

    [ -n "$sitemap" ] && sitemap_count=$((sitemap_count + 1))
    [ -n "$feed" ] && feed_count=$((feed_count + 1))
    [ "$schema" = "1" ] && schema_count=$((schema_count + 1))

    esc_domain=$(echo "$domain" | sed "s/'/''/g")
    esc_sitemap=$(echo "$sitemap" | sed "s/'/''/g")
    esc_feed=$(echo "$feed" | sed "s/'/''/g")

    cat >> "$BATCH_FILE" <<SQL
UPDATE shops SET sitemap_url='$esc_sitemap', feed_url='$esc_feed', schema_org=$schema, ai_readiness_score=$score, scan_status='scanned', last_scan=datetime('now') WHERE domain='$esc_domain';
SQL

done < "$RESULTS_DIR/domains.txt"

echo "COMMIT;" >> "$BATCH_FILE"

# 5. Zapis do Turso
echo "  Zapisuję do Turso..."
turso db shell "$DB" < "$BATCH_FILE" 2>/dev/null

# 6. Podsumowanie
echo ""
echo "=== Gotowe ==="
echo "  Przeskanowano: $scanned"
echo "  Z sitemap: $sitemap_count"
echo "  Z feedem: $feed_count"
echo "  Ze schema.org: $schema_count"

active=$(turso db shell "$DB" "SELECT COUNT(*) FROM shops WHERE scan_status='active';" 2>/dev/null | grep -o '[0-9]*' | tail -1)
scanned_total=$(turso db shell "$DB" "SELECT COUNT(*) FROM shops WHERE scan_status='scanned';" 2>/dev/null | grep -o '[0-9]*' | tail -1)
echo "  Active (do skanowania): $active"
echo "  Scanned total: $scanned_total"

# Cleanup
rm -rf "$RESULTS_DIR"
