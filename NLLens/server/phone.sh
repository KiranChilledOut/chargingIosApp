#!/usr/bin/env bash
# Looks after the phones your server knows, by the Support ID at the bottom of
# the app's Settings.
#
#   server/phone.sh owner   AB12-CD34    no limits, for your own phone
#   server/phone.sh free    AB12-CD34    back to the normal daily amount
#   server/phone.sh block   AB12-CD34    no more answers
#   server/phone.sh unblock AB12-CD34
#   server/phone.sh today                today's ten heaviest users, and the total
set -euo pipefail
cd "$(dirname "$0")"
[ -f wrangler.local.toml ] || { echo "Run ./setup.sh first."; exit 1; }
export WRANGLER_SEND_METRICS=false WRANGLER_HIDE_BANNER=true
sql() { npx --yes wrangler@4 d1 execute nllens -c wrangler.local.toml --remote --yes --command "$1"; }
# The Support ID is the first eight letters and digits of the phone's number.
letters="UPPER(REPLACE(REPLACE(id, '-', ''), '_', ''))"

case "${1:-}" in
  owner | free) change="plan = '$1'" ;;
  block) change="blocked = 1" ;;
  unblock) change="blocked = 0" ;;
  today)
    sql "SELECT CASE device WHEN 'all' THEN 'everyone' ELSE SUBSTR(UPPER(REPLACE(REPLACE(device, '-', ''), '_', '')), 1, 4) || '-' || SUBSTR(UPPER(REPLACE(REPLACE(device, '-', ''), '_', '')), 5, 4) END AS phone,
      requests, searches, ROUND(cost / 1000000.0, 4) AS dollars FROM usage WHERE day = DATE('now') ORDER BY cost DESC LIMIT 11;"
    exit ;;
  *) sed -n '2,10s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac

support=$(printf '%s' "${2:-}" | tr '[:lower:]' '[:upper:]')
# Checked, because it goes into the command below as it is.
[[ "$support" =~ ^[A-Z0-9]{4}-[A-Z0-9]{4}$ ]] || { echo "A Support ID looks like AB12-CD34."; exit 2; }
sql "UPDATE devices SET $change WHERE $letters LIKE '${support/-/}%' RETURNING SUBSTR(id, 1, 8) AS phone, plan, blocked;"
