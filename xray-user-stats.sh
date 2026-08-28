#!/usr/bin/env bash
#
# xray-user-stats.sh — per-client destination-domain report from Xray's
# access log. Requires the inbound to have "sniffing" enabled and the log
# level configured as described in install.sh's output.
#
# Usage:
#   ./xray-user-stats.sh                # summary for all clients, all time
#   ./xray-user-stats.sh andrey-phone    # only this client (email tag)
#   ./xray-user-stats.sh --today         # only today's log lines
#
# Note: Marzban tags each connection with the username you gave that user
# in the panel (sometimes shown as "username.inbound-tag" in the log) — run
# without a filter first to see the exact tag, then filter on it.
#
set -euo pipefail

LOG_FILE="${LOG_FILE:-/var/lib/marzban/access.log}"
FILTER_USER=""
TODAY_ONLY=0

for arg in "$@"; do
  case "$arg" in
    --today) TODAY_ONLY=1 ;;
    *) FILTER_USER="$arg" ;;
  esac
done

if [[ ! -f "$LOG_FILE" ]]; then
  echo "Log file not found: $LOG_FILE" >&2
  echo "Make sure Xray's access log is enabled (see install.sh output)." >&2
  exit 1
fi

SRC="$LOG_FILE"
TMP=""
if [[ $TODAY_ONLY -eq 1 ]]; then
  TODAY=$(date +%Y/%m/%d)
  TMP=$(mktemp)
  grep "^${TODAY}" "$LOG_FILE" > "$TMP" || true
  SRC="$TMP"
fi

# Typical access.log line:
# 2026/08/28 12:00:00 from 1.2.3.4:1111 accepted tcp:example.com:443 [tag] email: andrey-phone
# Step 1: extract "email<TAB>host" per line, count occurrences, print as
#         "email<TAB>count<TAB>host", sorted by email then count desc.
# Step 2: group into a readable report with one header per client.
awk -v filter="$FILTER_USER" '
{
  email = ""
  host  = ""
  if (match($0, /email: [^ ]+/)) {
    email = substr($0, RSTART + 7, RLENGTH - 7)
  }
  if (match($0, /accepted [a-z]+:[^ ]+/)) {
    seg = substr($0, RSTART + 9, RLENGTH - 9)
    split(seg, a, ":")
    host = a[2]
  }
  if (email == "" || host == "") next
  if (filter != "" && email != filter) next
  count[email "\t" host]++
}
END {
  for (k in count) {
    split(k, parts, "\t")
    printf "%s\t%06d\t%s\n", parts[1], count[k], parts[2]
  }
}
' "$SRC" \
  | sort -t$'\t' -k1,1 -k2,2r \
  | awk -F'\t' '
{
  if ($1 != last) { printf "\n=== %s ===\n", $1; last = $1 }
  count = $2 + 0
  printf "%6d  %s\n", count, $3
}
'

[[ -n "$TMP" ]] && rm -f "$TMP"
exit 0
