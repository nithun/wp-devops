#!/usr/bin/env bash
# bench.sh — the two-minute benchmark that tells you which layer is actually slow.
#
# WHY THIS EXISTS
#   We once modernized an entire WordPress stack — MariaDB -> Percona 8.4,
#   Apache/mod_php -> nginx + php-fpm, PHP 8.2 -> 8.4, buffer pool 128M -> 1G —
#   and the page went from 1.58s to 1.55s. Thirty milliseconds. The bottleneck
#   was single-thread CPU inside PHP, which none of those four layers touch.
#
#   These three numbers took two minutes to collect and would have predicted it:
#     PHP loop   0.192s vs 0.143s   (only 1.34x slower)
#     DB query   0.0099s vs 0.0040s (2.5x slower)
#     Disk write 159 MB/s vs 256 MB/s
#
#   Modest per-layer deltas, compounding across the hundreds of queries a
#   WordPress page makes. See lessons L-001.
#
# USAGE
#   ./bench.sh                          # benchmark the local host
#   ./bench.sh --url https://site.com   # also measure real TTFB, cold and warm
#   ./bench.sh --wp-container my-wp-1   # run PHP/DB tests inside a container
#
#   Run it on BOTH hosts before a migration. Compare, then decide.
set -uo pipefail

URL=""
WP_CONTAINER=""
DB_CONTAINER=""

while [ $# -gt 0 ]; do
  case "$1" in
    --url)          URL="${2:-}"; shift 2 ;;
    --wp-container) WP_CONTAINER="${2:-}"; shift 2 ;;
    --db-container) DB_CONTAINER="${2:-}"; shift 2 ;;
    -h|--help)      sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

php_run() {
  if [ -n "$WP_CONTAINER" ]; then
    docker exec -i "$WP_CONTAINER" php "$@"
  else
    php "$@"
  fi
}

hr() { printf '%s\n' "------------------------------------------------------------"; }

echo "wp-devops bench — $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
echo "host: $(uname -srm)"
hr

# --- 1. CPU: single-thread, which is what PHP rendering actually depends on ---
# WordPress rendering is one request on one core. Total core count is irrelevant
# here; clock speed and IPC are what move the number.
echo "[1/4] CPU — PHP tight loop (single-thread)"
if command -v php >/dev/null 2>&1 || [ -n "$WP_CONTAINER" ]; then
  php_run -r '
    $t = microtime(true);
    $x = 0;
    for ($i = 0; $i < 10000000; $i++) { $x += $i % 7; }
    printf("      php loop (10M iterations): %.3fs\n", microtime(true) - $t);
  ' 2>/dev/null || echo "      SKIPPED — php not runnable here"
else
  echo "      SKIPPED — no php on PATH (use --wp-container)"
fi

# Report the clock, since that is the number that explains a slow result.
if [ -r /proc/cpuinfo ]; then
  MHZ=$(awk -F: '/cpu MHz/ {printf "%.0f", $2; exit}' /proc/cpuinfo 2>/dev/null)
  MODEL=$(awk -F: '/model name/ {sub(/^ /,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null)
  [ -n "${MHZ:-}" ] && echo "      cpu: ${MODEL:-unknown} @ ${MHZ} MHz"
elif command -v sysctl >/dev/null 2>&1; then
  echo "      cpu: $(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)"
fi
hr

# --- 2. Disk: sequential write ---
# Not the whole story for a database, but a 2x gap here shows up in every
# uncached page load. conv=fdatasync so we measure the disk, not the page cache.
echo "[2/4] Disk — sequential write (512 MB)"
TMPF="$(mktemp -t wpbench.XXXXXX)"
# conv=fdatasync is GNU-only; BSD/macOS dd rejects it. Probe once, then fall
# back to an explicit sync so the number still reflects the disk, not the page
# cache. (Your servers are probably GNU; your laptop probably isn't.)
if dd if=/dev/zero of=/dev/null bs=1 count=1 conv=fdatasync >/dev/null 2>&1; then
  dd if=/dev/zero of="$TMPF" bs=1M count=512 conv=fdatasync 2>&1 | tail -1 | sed 's/^/      /'
else
  dd if=/dev/zero of="$TMPF" bs=1m count=512 2>&1 | tail -1 | sed 's/^/      /'
  sync
  echo "      (no conv=fdatasync on this dd — figure includes page cache, so it reads high)"
fi
rm -f "$TMPF"
hr

# --- 3. Database: one simple query, round-trip included ---
# A WordPress page makes hundreds of these. A 2.5x per-query gap is not "fine".
echo "[3/4] Database — single query round-trip"
if [ -n "$DB_CONTAINER" ]; then
  docker exec -i "$DB_CONTAINER" sh -c '
    t0=$(date +%s%N)
    mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT 1;" >/dev/null 2>&1
    t1=$(date +%s%N)
    echo "      single query: $(( (t1 - t0) / 1000000 )) ms (incl. client startup)"
  ' || echo "      SKIPPED — could not query container"
else
  echo "      SKIPPED — pass --db-container to measure"
  echo "      Also worth checking by hand:"
  echo "        SHOW ENGINE INNODB STATUS\\G   -> buffer pool hit rate (target >99%, see L-006)"
  echo "        SHOW GLOBAL STATUS LIKE 'Innodb_buffer_pool_wait_free';  -> should be 0"
fi
hr

# --- 4. Real TTFB, cold and warm ---
# Two requests, because the difference between them IS the page cache. If run 1
# and run 2 are the same, you have no working page cache — regardless of what
# any plugin's dashboard claims.
echo "[4/4] TTFB — real request, cold then warm"
if [ -n "$URL" ]; then
  for i in 1 2 3; do
    # GET, never HEAD: HEAD skips GET-only header logic and always looks
    # uncached, which sends you chasing a problem that does not exist (L-003).
    OUT=$(curl -s -o /dev/null -w '%{time_starttransfer} %{http_code}' "$URL" 2>/dev/null)
    printf '      run %d: %ss (HTTP %s)\n' "$i" "${OUT% *}" "${OUT#* }"
  done
  echo
  echo "      cache headers:"
  curl -s -o /dev/null -D - "$URL" 2>/dev/null \
    | grep -iE '^(x-cache|x-cache-status|cf-cache-status|age|cache-control|set-cookie)' \
    | sed 's/^/        /' || echo "        (none seen)"
  echo
  echo "      Reading this:"
  echo "        run 2/3 same as run 1        -> no page cache is working"
  echo "        set-cookie present           -> a CDN will refuse to cache this (L-002)"
  echo "        cf-cache-status: DYNAMIC     -> never asked to cache; fix the rule (L-003)"
  echo "        cf-cache-status: BYPASS      -> a header forbade it; fix the header (L-003)"
else
  echo "      SKIPPED — pass --url https://yoursite.com"
fi
hr

cat <<'EOF'
How to use these numbers
  Run this on the OLD host and the NEW host before migrating for speed.
  If the per-layer gaps are small (<1.5x CPU, <2x disk), a stack change will
  buy you close to nothing — and a page cache will buy you 10-100x.

  Fix in this order:
    1. page cache      (anonymous HTML)   typically 10-100x
    2. object cache    (logged-in pages)  typically 2-3x
    3. opcache / realpath sizing
    4. process manager (fpm children, prefork workers)
    5. database engine / PHP version      -> for supportability, not speed

  Record the results in .claude/memory/site-profile.md with today's date.
EOF
