#!/bin/bash
# =============================================================================
# otwarty-sklep/index — Pipeline
#
# Cały flow danych:
#   1. DISCOVER  — zbiera domeny → Turso (pending)
#   2. VERIFY    — sprawdza HTTP → Turso (active/dead)
#   3. SCAN      — meta: platforma, sitemap, feed, schema → Turso (scanned)
#   4. SYNC      — Turso → registry.jsonl (append nowe/zmienione)
#   5. IMPORT    — registry.jsonl → Turso (community PR-y)
#
# Użycie:
#   bash scanner/pipeline.sh discover [limit]
#   bash scanner/pipeline.sh verify [limit]
#   bash scanner/pipeline.sh scan [limit]
#   bash scanner/pipeline.sh sync
#   bash scanner/pipeline.sh import
#   bash scanner/pipeline.sh status
#
# =============================================================================

set -euo pipefail

DB="otwarty-sklep-index"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REGISTRY="$REPO_DIR/registry.jsonl"
BATCH_FILE="/tmp/otwarty-sklep-batch.sql"

# --- Helpers ---

sql() {
    turso db shell "$DB" "$1" 2>/dev/null
}

sql_value() {
    turso db shell "$DB" "$1" 2>/dev/null | tail -1 | xargs
}

random_ua() {
    local agents=(
        "Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"
        "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/125.0.0.0 Safari/537.36"
    )
    echo "${agents[$((RANDOM % ${#agents[@]}))]}"
}

fetch() {
    curl -sL --max-time "${2:-10}" -H "User-Agent: $(random_ua)" -H "Accept-Language: pl,en;q=0.5" "$1" 2>/dev/null
}

escape_sql() {
    echo "$1" | sed "s/'/''/g"
}

# =============================================================================
# DISCOVER — zbiera domeny z Common Crawl
# =============================================================================
cmd_discover() {
    local limit="${1:-all}"
    echo "=== DISCOVER ==="

    # Pobierz domeny .pl z Common Crawl (pattern sklepowy)
    echo "  Pobieranie z Common Crawl index..."

    local pattern='(sklep|shop|store|market|kup|hurt|drogeria|apteka|agd|rtv|obuwie|buty|meble|moda|odziezow|kosmetyk|zegarki|perfum|elektronik|narzedzi|ogrodo)'
    local ignore='(shoparena\.pl|shoper\.pl|sky-shop\.pl|shopgold\.pl|facebook|google|youtube|allegro\.pl$|ceneo\.pl$|olx\.pl)'

    > /tmp/cc_discover.txt

    for i in 254 255 256 257 258 259; do
        echo -n "  cdx-00${i}.gz: "
        curl -sL --max-time 180 \
            "https://data.commoncrawl.org/cc-index/collections/CC-MAIN-2025-51/indexes/cdx-00${i}.gz" \
            | gunzip 2>/dev/null \
            | grep '^pl,' \
            | grep -oP '^pl,([^)]+)\)' \
            | sed 's/^pl,//; s/)$//' \
            | sort -u \
            >> /tmp/cc_discover.txt
        echo "$(wc -l < /tmp/cc_discover.txt) domen"
    done

    # Konwertuj reversed domains → normalne + filtruj
    python3 -c "
import re, sys

pattern = re.compile(r'$pattern', re.I)
ignore = re.compile(r'$ignore', re.I)

domains = set()
with open('/tmp/cc_discover.txt') as f:
    for line in f:
        parts = line.strip().split(',')
        if not parts or not parts[0]: continue
        reversed_parts = parts[::-1]
        domain = '.'.join(reversed_parts) + '.pl'
        if parts[-1] in ('com', 'net', 'org', 'eu', 'info', 'biz', 'io'):
            domain = '.'.join(reversed_parts)
        domain = domain.lower().strip()
        if len(domain) < 5: continue
        if not pattern.search(domain): continue
        if ignore.search(domain): continue
        domains.add(domain)

with open('/tmp/cc_filtered.txt', 'w') as f:
    for d in sorted(domains):
        f.write(d + '\n')
print(f'{len(domains)} domen po filtrach')
"

    local count
    count=$(wc -l < /tmp/cc_filtered.txt)
    echo "  Znaleziono: $count domen"

    # Batch insert do Turso
    echo "  Wgrywam do Turso..."
    python3 -c "
with open('/tmp/cc_filtered.txt') as f:
    domains = [line.strip() for line in f if line.strip()]

print('BEGIN;')
batch = []
for d in domains:
    d = d.replace(\"'\", \"''\")
    batch.append(f\"('{d}')\")
    if len(batch) >= 500:
        print('INSERT OR IGNORE INTO shops (domain) VALUES')
        print(','.join(batch) + ';')
        batch = []
if batch:
    print('INSERT OR IGNORE INTO shops (domain) VALUES')
    print(','.join(batch) + ';')
print('COMMIT;')
" > "$BATCH_FILE"

    turso db shell "$DB" < "$BATCH_FILE" 2>/dev/null

    local total
    total=$(sql_value "SELECT COUNT(*) FROM shops;")
    echo "  Total w Turso: $total"
    echo ""
}

# =============================================================================
# VERIFY — sprawdza HTTP status domen 'pending'
# =============================================================================
cmd_verify() {
    local limit="${1:-100}"
    echo "=== VERIFY (limit: $limit) ==="

    # Pobierz batch domen
    local domains
    domains=$(sql "SELECT domain FROM shops WHERE scan_status = 'pending' LIMIT $limit;" | tail -n +2)

    local total
    total=$(echo "$domains" | grep -c '.' || echo 0)
    echo "  Do sprawdzenia: $total"

    [ "$total" -eq 0 ] && { echo "  Brak pending."; return; }

    # Sprawdzaj i zbieraj wyniki
    echo "BEGIN;" > "$BATCH_FILE"

    local count=0 alive=0 dead=0
    while read -r domain; do
        [ -z "$domain" ] && continue
        domain=$(echo "$domain" | xargs)
        count=$((count + 1))

        local status
        status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 8 \
            -H "User-Agent: $(random_ua)" "https://$domain" 2>/dev/null)

        if [ "$status" = "000" ] || [ "$status" = "0" ]; then
            status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 8 \
                -H "User-Agent: $(random_ua)" "http://$domain" 2>/dev/null)
        fi

        local new_status="dead"
        if [ "$status" = "200" ] || [ "$status" = "301" ] || [ "$status" = "302" ]; then
            new_status="active"
            alive=$((alive + 1))
        else
            dead=$((dead + 1))
        fi

        local esc_domain
        esc_domain=$(escape_sql "$domain")
        echo "UPDATE shops SET scan_status='$new_status', last_scan=datetime('now') WHERE domain='$esc_domain';" >> "$BATCH_FILE"

        # Progress co 10
        if [ $((count % 10)) -eq 0 ]; then
            echo "  [$count/$total] alive=$alive dead=$dead"
        fi

        sleep $((RANDOM % 2 + 1))
    done <<< "$domains"

    echo "COMMIT;" >> "$BATCH_FILE"

    # Batch update Turso
    echo "  Zapisuję do Turso..."
    turso db shell "$DB" < "$BATCH_FILE" 2>/dev/null

    echo "  Gotowe: $alive active, $dead dead (z $total)"
    echo "  Pending: $(sql_value "SELECT COUNT(*) FROM shops WHERE scan_status='pending';")"
    echo ""
}

# =============================================================================
# SCAN — metacharakterystyka domen 'active'
# =============================================================================
cmd_scan() {
    local limit="${1:-50}"
    echo "=== SCAN (limit: $limit) ==="

    local domains
    domains=$(sql "SELECT domain FROM shops WHERE scan_status = 'active' LIMIT $limit;" | tail -n +2)

    local total
    total=$(echo "$domains" | grep -c '.' || echo 0)
    echo "  Do skanowania: $total"

    [ "$total" -eq 0 ] && { echo "  Brak active."; return; }

    echo "BEGIN;" > "$BATCH_FILE"

    local count=0
    while read -r domain; do
        [ -z "$domain" ] && continue
        domain=$(echo "$domain" | xargs)
        count=$((count + 1))

        echo -n "  [$count/$total] $domain: "

        local html
        html=$(fetch "https://$domain" 15)
        [ -z "$html" ] && html=$(fetch "http://$domain" 15)

        if [ -z "$html" ]; then
            echo "no response"
            sleep 2
            continue
        fi

        # Platform
        local platform="unknown"
        if echo "$html" | grep -qi "shoper"; then platform="shoper"
        elif echo "$html" | grep -qi "woocommerce\|wp-content.*woo"; then platform="woocommerce"
        elif echo "$html" | grep -qi "prestashop"; then platform="prestashop"
        elif echo "$html" | grep -qi "idosell\|iai-shop"; then platform="idosell"
        elif echo "$html" | grep -qi "shopify"; then platform="shopify"
        elif echo "$html" | grep -qi "magento"; then platform="magento"
        elif echo "$html" | grep -qi "sky-shop"; then platform="skyshop"
        elif echo "$html" | grep -qi "redcart"; then platform="redcart"
        fi

        # Schema.org
        local schema=0
        echo "$html" | grep -qi "schema\.org.*Product\|application/ld+json" && schema=1

        # Sitemap
        local sitemap=""
        local sitemap_status
        sitemap_status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 5 "https://$domain/sitemap.xml" 2>/dev/null)
        [ "$sitemap_status" = "200" ] && sitemap="https://$domain/sitemap.xml"

        # Feed
        local feed=""
        for path in /feed/products.xml /export/products.xml /products.xml /feed.xml /product-feed.xml; do
            local feed_status
            feed_status=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 5 "https://$domain$path" 2>/dev/null)
            if [ "$feed_status" = "200" ]; then
                feed="https://$domain$path"
                break
            fi
        done

        # Title
        local title
        title=$(echo "$html" | grep -oP '<title>\K[^<]+' | head -1 | cut -c1-100 | sed "s/'/''/g")

        # Score
        local score=1  # żyje = 1
        [ -n "$sitemap" ] && score=$((score + 3))
        [ -n "$feed" ] && score=$((score + 3))
        [ "$schema" = "1" ] && score=$((score + 2))
        [ "$platform" != "unknown" ] && score=$((score + 1))

        echo "platform=$platform sitemap=$([ -n "$sitemap" ] && echo Y || echo N) feed=$([ -n "$feed" ] && echo Y || echo N) schema=$schema score=$score"

        local esc_domain esc_sitemap esc_feed esc_title
        esc_domain=$(escape_sql "$domain")
        esc_sitemap=$(escape_sql "$sitemap")
        esc_feed=$(escape_sql "$feed")
        esc_title=$(escape_sql "$title")

        cat >> "$BATCH_FILE" <<SQL
UPDATE shops SET
  platform='$platform',
  sitemap_url='$esc_sitemap',
  feed_url='$esc_feed',
  schema_org=$schema,
  name='$esc_title',
  ai_readiness_score=$score,
  scan_status='scanned',
  last_scan=datetime('now')
WHERE domain='$esc_domain';
SQL

        sleep $((RANDOM % 3 + 2))
    done <<< "$domains"

    echo "COMMIT;" >> "$BATCH_FILE"

    echo "  Zapisuję do Turso..."
    turso db shell "$DB" < "$BATCH_FILE" 2>/dev/null

    echo "  Przeskanowano: $count"
    echo ""
}

# =============================================================================
# SYNC — Turso → registry.jsonl (pełny eksport, 1 linia = 1 rekord)
# Dead sklepy nie są usuwane — mają status "dead"
# =============================================================================
cmd_sync() {
    echo "=== SYNC (Turso → registry.jsonl) ==="

    local before=0
    [ -f "$REGISTRY" ] && before=$(wc -l < "$REGISTRY")

    # Pełny eksport z Turso — wszystko co nie jest pending
    sql "SELECT json_object(
        'domain', domain,
        'status', scan_status,
        'added', first_seen,
        'scanned', last_scan,
        'platform', platform,
        'sitemap', sitemap_url,
        'feed', feed_url,
        'schema_org', CASE WHEN schema_org = 1 THEN json('true') ELSE json('false') END,
        'score', ai_readiness_score,
        'name', name
    ) FROM shops WHERE scan_status != 'pending' ORDER BY domain;" | grep '^{' > "$REGISTRY"

    local after
    after=$(wc -l < "$REGISTRY")

    echo "  Wyeksportowano: $after rekordów"
    echo "  Poprzednio: $before"
    echo "  Git diff pokaże tylko zmienione/dodane/usunięte linie"
    echo "  Plik: $REGISTRY"
    echo ""
}

# =============================================================================
# IMPORT — registry.jsonl → Turso (community PR-y)
# =============================================================================
cmd_import() {
    echo "=== IMPORT (registry.jsonl → Turso) ==="

    [ ! -f "$REGISTRY" ] && { echo "  Brak pliku $REGISTRY"; return; }

    echo "BEGIN;" > "$BATCH_FILE"

    local count=0
    while read -r line; do
        [ -z "$line" ] && continue
        local domain status
        domain=$(echo "$line" | python3 -c "import json,sys; print(json.loads(sys.stdin.readline()).get('domain',''))" 2>/dev/null)
        [ -z "$domain" ] && continue
        domain=$(escape_sql "$domain")

        echo "INSERT OR IGNORE INTO shops (domain) VALUES ('$domain');" >> "$BATCH_FILE"
        count=$((count + 1))
    done < "$REGISTRY"

    echo "COMMIT;" >> "$BATCH_FILE"

    turso db shell "$DB" < "$BATCH_FILE" 2>/dev/null

    echo "  Przetworzono: $count linii"
    echo "  Total w Turso: $(sql_value "SELECT COUNT(*) FROM shops;")"
    echo ""
}

# =============================================================================
# STATUS — pokaż stan
# =============================================================================
cmd_status() {
    echo "=== STATUS ==="
    echo "  Turso: $DB"
    echo ""
    sql "SELECT scan_status, COUNT(*) as cnt FROM shops GROUP BY scan_status ORDER BY cnt DESC;"
    echo ""
    sql "SELECT platform, COUNT(*) as cnt FROM shops WHERE scan_status = 'scanned' GROUP BY platform ORDER BY cnt DESC;"
    echo ""
    echo "  registry.jsonl: $(wc -l < "$REGISTRY" 2>/dev/null || echo 0) linii"
    echo ""
}

# =============================================================================
# MAIN
# =============================================================================
case "${1:-status}" in
    discover) cmd_discover "${2:-}" ;;
    verify)   cmd_verify "${2:-100}" ;;
    scan)     cmd_scan "${2:-50}" ;;
    sync)     cmd_sync ;;
    import)   cmd_import ;;
    status)   cmd_status ;;
    *)
        echo "Użycie: $0 {discover|verify|scan|sync|import|status}"
        echo ""
        echo "  discover [limit]  — zbiera domeny z Common Crawl → Turso"
        echo "  verify [limit]    — sprawdza HTTP status → Turso (active/dead)"
        echo "  scan [limit]      — meta: platforma, sitemap, feed → Turso (scanned)"
        echo "  sync              — Turso → registry.jsonl (append)"
        echo "  import            — registry.jsonl → Turso (community PR-y)"
        echo "  status            — pokaż stan bazy"
        ;;
esac
