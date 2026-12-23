#!/usr/bin/env bash
# Gets NL Lens ready for the App Store: puts your server on Cloudflare, gives
# it your keys, and tells the app where it is.
#
#   ./setup.sh
#
# Your keys are typed in here and go straight to Cloudflare. They are not
# shown, not saved on this Mac, and never in the app. Safe to run again: it
# remembers your answers, and only asks for a key when you want to change it.
#
# Needs Node.js 22.19 or newer (nodejs.org) and a free Cloudflare account.
set -euo pipefail
cd "$(dirname "$0")"

LOCAL=Config/Local.xcconfig
ANSWERS=server/setup.local.json
export WRANGLER_SEND_METRICS=false WRANGLER_HIDE_BANNER=true

bold() { printf '\n\033[1m%s\033[0m\n' "$1"; }
stop() { printf '\n\033[31m%s\033[0m\n' "$1" >&2; exit 1; }

# One value out of an earlier run, or nothing.
from_config() { [ -f "$LOCAL" ] && sed -n "s/^$1 *= *//p" "$LOCAL" | tail -1 || true; }
from_answers() {
  [ -f "$ANSWERS" ] || return 0
  node -e 'process.stdout.write(String(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))[process.argv[2]] ?? ""))' "$ANSWERS" "$1"
}
# ask VARIABLE "Question" "default" 'pattern' "what is wrong with it"
ask() {
  local answer
  while true; do
    if [ -n "$3" ]; then read -r -p "$2 [$3]: " answer; else read -r -p "$2: " answer; fi
    answer="${answer:-$3}"
    if [[ "$answer" =~ $4 ]]; then printf -v "$1" '%s' "$answer"; return; fi
    echo "  $5"
  done
}

command -v node >/dev/null || stop "Node.js is not installed. Get it from https://nodejs.org, then run this again."
# What Cloudflare's own tool asks for, checked before you have typed anything.
node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 19) ? 0 : 1)' \
  || stop "Node.js $(node --version) is too old. Install version 22.19 or newer from https://nodejs.org."
wrangler() { npx --yes wrangler@4 "$@"; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

bold "1 of 4  Your app"
# The team is written in the certificate Xcode made when it first ran an app
# of yours on your phone.
team=$(from_config DEVELOPMENT_TEAM)
if [ -z "$team" ] && command -v security >/dev/null; then
  security find-certificate -a -c "Apple Development" -p 2>/dev/null \
    | awk -v folder="$scratch" '/BEGIN CERTIFICATE/ { n++ } n { print > (folder "/" n ".pem") }' || true
  for certificate in "$scratch"/*.pem; do
    [ -e "$certificate" ] && openssl x509 -in "$certificate" -noout -subject 2>/dev/null || true
  done | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*O ?= ?([^,/]*).*/  \1  \2/p' | sort -u > "$scratch/teams"
  if [ -s "$scratch/teams" ]; then
    echo "Teams found on this Mac:"
    cat "$scratch/teams"
    [ "$(wc -l < "$scratch/teams")" -eq 1 ] && team=$(awk '{ print $1 }' "$scratch/teams")
  fi
fi
echo "Your Team ID is on developer.apple.com > Account > Membership details. Use the paid team."
ask team "Team ID" "$team" '^[A-Z0-9]{10}$' "A Team ID is 10 capital letters and digits."
ask bundle "Bundle ID, e.g. com.yourname.nllens. It cannot be changed once the app is in the store" \
  "$(from_config APP_BUNDLE_ID)" '^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)+$' "Letters, digits, dashes and at least one dot."

bold "2 of 4  Your privacy policy"
echo "Apple requires one, and your server hosts it. It names who is responsible and how to reach them."
ask publisher "Your name or company, as it should be shown" "$(from_answers publisher)" '..' "This is required by law in the EU."
ask email "Contact email, shown publicly" "$(from_answers email)" '^[^ @]+@[^ @]+\.[^ @]+$' "That is not an email address."
echo
echo "Nebius keeps what is sent to it unless Zero Data Retention is on. Turn it on in your Nebius"
echo "Token Factory account, on your profile page. The policy then says that nothing is kept."
ask zero "Is Zero Data Retention on? yes/no" "$(from_answers zeroRetention)" '^(yes|no)$' "Type yes or no. Your policy says what you answer, so it has to be true."

bold "3 of 4  Your server"
# The whole answer first, then a look in it: an older wrangler fails when its
# reader stops early, which would pass for being logged out.
[[ "$(wrangler whoami 2>&1 || true)" == *"You are logged in"* ]] || wrangler login
database=$(from_answers database)
if [ -z "$database" ]; then
  find_id() { grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1 || true; }
  # From an empty folder, so it does not offer to edit wrangler.toml.
  output=$(cd "$scratch" && wrangler d1 create nllens 2>&1 || true)
  database=$(printf '%s' "$output" | find_id)
  # Already there from an earlier run: look it up instead.
  [ -n "$database" ] || database=$(wrangler d1 list --json 2>/dev/null | node -e '
    let text = ""; process.stdin.on("data", (part) => (text += part)).on("end", () => {
      const found = JSON.parse(text.slice(text.indexOf("["))).find((item) => item.name === "nllens");
      process.stdout.write(found?.uuid ?? "");
    });' || true)
  [ -n "$database" ] || { echo "$output"; stop "Cloudflare did not make a database. Its answer is above."; }
fi

node - "$ANSWERS" "$database" "$publisher" "$email" "$zero" "$team.$bundle" <<'NODE'
const fs = require('node:fs');
const [, , file, database, publisher, email, zeroRetention, app] = process.argv;
fs.writeFileSync(file, `${JSON.stringify({ database, publisher, email, zeroRetention }, null, 2)}\n`);
// Written as JSON strings, which TOML reads the same way, so a quote in a
// name cannot break the file.
const values = {
  REPLACE_WITH_DATABASE_ID: database, REPLACE_WITH_APP_ID: app, REPLACE_WITH_PUBLISHER: publisher,
  REPLACE_WITH_CONTACT_EMAIL: email, REPLACE_WITH_ZERO_DATA_RETENTION: zeroRetention,
};
let config = fs.readFileSync('server/wrangler.toml', 'utf8');
for (const [name, value] of Object.entries(values)) config = config.replace(`"${name}"`, () => JSON.stringify(value));
fs.writeFileSync('server/wrangler.local.toml', config);
NODE

cd server
CONFIG=(-c wrangler.local.toml)
wrangler d1 execute nllens "${CONFIG[@]}" --remote --file=schema.sql --yes >/dev/null
tries=6
if ! output=$(wrangler deploy "${CONFIG[@]}" 2>&1); then
  # The first server on an account needs a workers.dev name, which Cloudflare
  # asks for when it can see a person. Asked once, then done as before.
  if [[ "$output" == *"workers.dev subdomain"* ]]; then
    tries=40
    echo
    echo "Cloudflare now asks for a name for your web address, once for your whole account. Say yes, and"
    echo "type something short, such as nllens: small letters, digits and dashes. Everyone can see it: it"
    echo "is in the link to your privacy policy."
    echo
  fi
  wrangler deploy "${CONFIG[@]}" || stop "The server could not be deployed. The reason is above."
  output=$(wrangler deploy "${CONFIG[@]}" 2>&1) || { echo "$output"; stop "The server could not be deployed. The reason is above."; }
fi
host=$(printf '%s' "$output" | grep -oE 'https://[A-Za-z0-9.-]+\.workers\.dev' | head -1 | sed 's#https://##' || true)
[ -n "$host" ] || { echo "$output"; stop "Deployed, but Cloudflare did not say at which address. It may be above."; }
echo "Your server is at https://$host"

bold "4 of 4  Your keys"
saved=$(wrangler secret list "${CONFIG[@]}" 2>/dev/null || echo "[]")
has() { printf '%s' "$saved" | grep -q "\"$1\""; }
# Read without showing it, and handed over on standard input: a key given as
# an argument could be read in the list of running programs.
put() {
  local label="$1" name="$2" pattern="$3" value
  if has "$name"; then
    read -r -p "$label is set. Replace it? [y/N] " value
    [[ "$value" =~ ^[Yy] ]] || return 0
  fi
  while true; do
    read -r -s -p "Paste your $label (it stays hidden), then Enter: " value; echo
    value="${value//[[:space:]\"\']/}"
    [[ "$value" =~ $pattern ]] && break
    echo "  That does not look like a $label."
  done
  printf '%s' "$value" | wrangler secret put "$name" "${CONFIG[@]}" >/dev/null 2>&1 || stop "Cloudflare did not accept the $label. Run ./setup.sh again."
  echo "  Saved on your server."
}
put "Nebius API key" NEBIUS_API_KEY '^.{20,}$'
put "Tavily API key" TAVILY_API_KEY '^tvly-.{10,}$'
# Seals the challenges phones answer. Nobody needs to know it, you included.
has RELAY_SECRET || node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("hex"))' \
  | wrangler secret put RELAY_SECRET "${CONFIG[@]}" >/dev/null 2>&1 || stop "Cloudflare did not save the server's own secret. Run ./setup.sh again."
cd ..

cat > "$LOCAL" <<CONFIG
// Written by ./setup.sh. Stays on this Mac.
DEVELOPMENT_TEAM = $team
APP_BUNDLE_ID = $bundle
RELAY_HOST = $host
CONFIG

echo
if [ "$tries" -gt 6 ]; then echo "Checking. A new address takes a few minutes to start working..."; else echo "Checking..."; fi
for ((attempt = 0; attempt < tries; attempt++)); do
  health=$(curl -fsS -m 10 "https://$host/health" 2>/dev/null || true)
  [[ "$health" == *'"inference":true'*'"search":true'*'"enrolment":true'* ]] && ready=yes && break
  sleep 5
done
[ "${ready:-}" = yes ] || stop "The server is not answering as it should yet, but everything is set up. Give it a few minutes, then open https://$host/health. All values should be true."

bold "Done."
cat <<DONE
Your server answers, and only for $bundle signed by team $team.

  Privacy policy   https://$host/privacy    <- read it: it is yours, and has to be true
  Support page     https://$host/support

Next: open NLLens.xcodeproj, run it once on your own iPhone, then follow PUBLISH.md.
DONE
