#!/usr/bin/env bash
# 📡 Signals → https://194-242-56-10.sslip.io/m/gh
#
# flush-item-cache.sh — remove the Item attr-value cache keys from a Valkey/Redis
# node using SCAN + UNLINK (both non-blocking; UNLINK frees memory async).
#
# Defaults target prod6 db0 and the Item attr pattern (phpweb-prod6_ar_network_*_i_*).
# Starts in dry-run: it counts matches and prints samples so you can eyeball the
# pattern BEFORE anything is deleted. Pass "delete" to actually remove them.
#
# Usage:
#   ./flush-item-cache.sh              # dry-run: count + sample
#   ./flush-item-cache.sh delete       # delete after a typed confirmation
#
# Tunables (env vars):
#   HOST  PORT  DB
#   PATTERN      glob to match (keep it specific!)
#   SCAN_COUNT   keys per SCAN iteration (default 500)
#   BATCH        keys per UNLINK call (default 500)
#   SLEEP_MS     pause between UNLINK batches to go gentle (default 0)
#
# Scope to one tenant to chunk the work, e.g.:
#   PATTERN='phpweb-prod6_ar_network_1002_i_*' ./flush-item-cache.sh delete

set -euo pipefail

HOST="${HOST:-redis-prod6}"
PORT="${PORT:-6379}"
DB="${DB:-0}"
PATTERN="${PATTERN:-phpweb-prod6_ar_network_*_i_*}"
SCAN_COUNT="${SCAN_COUNT:-500}"
BATCH="${BATCH:-500}"
SLEEP_MS="${SLEEP_MS:-0}"
MODE="${1:-dry-run}"

redis() { redis-cli -h "$HOST" -p "$PORT" -n "$DB" "$@"; }

# Refuse patterns that would match the whole keyspace.
case "$PATTERN" in
"" | "*" | "*_*")
    echo "Refusing: pattern '$PATTERN' is too broad." >&2
    exit 1
    ;;
esac

echo "Host:    $HOST:$PORT (db$DB)"
echo "Pattern: $PATTERN"
echo "Mode:    $MODE"
echo

redis PING >/dev/null || {
    echo "Cannot reach $HOST" >&2
    exit 1
}

if [[ "$MODE" == "dry-run" ]]; then
    echo "Counting matches (SCAN walks the whole keyspace, so this takes a while)…"
    total=0
    samples=()
    while IFS= read -r key; do
        total=$((total + 1))
        [[ ${#samples[@]} -lt 10 ]] && samples+=("$key")
        # Live progress so a long scan isn't silent.
        [[ $((total % 50000)) -eq 0 ]] && printf '\r  matched so far: %d' "$total"
    done < <(redis --scan --pattern "$PATTERN" --count "$SCAN_COUNT")
    printf '\rMatched: %d key(s)          \n' "$total"
    [[ ${#samples[@]} -gt 0 ]] && printf '  sample: %s\n' "${samples[@]}"
    echo
    echo "Looks right? Re-run with:  $0 delete"
    exit 0
fi

if [[ "$MODE" != "delete" ]]; then
    echo "Unknown mode '$MODE' (use: dry-run | delete)" >&2
    exit 1
fi

read -r -p "UNLINK all keys matching '$PATTERN' on $HOST? Type 'yes': " ok
[[ "$ok" == "yes" ]] || {
    echo "Aborted."
    exit 0
}

deleted=0
batch=()
flush_batch() {
    [[ ${#batch[@]} -eq 0 ]] && return 0
    redis UNLINK "${batch[@]}" >/dev/null
    deleted=$((deleted + ${#batch[@]}))
    batch=()
    printf '\r  unlinked: %d' "$deleted"
    if [[ "$SLEEP_MS" -gt 0 ]]; then
        sleep "$(awk "BEGIN{print $SLEEP_MS/1000}")"
    fi
    # Always return 0: this is called via `... && flush_batch`, and a non-zero
    # return there trips `set -e` and aborts the whole run after one batch.
    return 0
}

while IFS= read -r key; do
    batch+=("$key")
    [[ ${#batch[@]} -ge $BATCH ]] && flush_batch
done < <(redis --scan --pattern "$PATTERN" --count "$SCAN_COUNT")
flush_batch

echo
echo "Done. Unlinked $deleted key(s)."
