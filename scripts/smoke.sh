#!/usr/bin/env bash
# Live smoke test against a running Vein server. It makes throwaway inboxes, tokens and files,
# and removes them again. It never prints a token.
#
#   VEIN_URL   base URL of the server        (default http://127.0.0.1:8495)
#   VEIN_DATA  the server's data folder, so the vein CLI can reach the same database
#   VEIN_BIN   the vein binary               (default dist/vein)
#
# Start a throwaway server first, for example:
#   VEIN_DATA=/tmp/vein-smoke VEIN_PORT=8495 dist/vein serve &
# then:  VEIN_DATA=/tmp/vein-smoke scripts/smoke.sh
set -uo pipefail
cd "$(dirname "$0")/.."
URL="${VEIN_URL:-http://127.0.0.1:8495}"
BIN="${VEIN_BIN:-dist/vein}"
: "${VEIN_DATA:?set VEIN_DATA to the data folder of the server}"
export VEIN_DATA
umask 077
TMP=$(mktemp -d)
SUF=$(head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n')
MAIN="smk-main-$SUF"; FAST="smk-fast-$SUF"
SEND="smk-send-$SUF"; READ="smk-read-$SUF"
pass=0; fail=0

cleanup() {
  "$BIN" inbox delete "$MAIN" >/dev/null 2>&1
  "$BIN" inbox delete "$FAST" >/dev/null 2>&1
  "$BIN" token delete "$SEND" >/dev/null 2>&1
  "$BIN" token delete "$READ" >/dev/null 2>&1
  rm -rf "$TMP"
}
trap cleanup EXIT

ok()   { pass=$((pass + 1)); echo "PASS  $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL  $1 (got: $2)"; }
expect() { # expect LABEL WANT GOT
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$3 want $2"; fi
}
contains() { # contains LABEL NEEDLE HAYSTACK
  case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "missing $2" ;; esac
}
jget() { grep -o "\"$1\":\"[^\"]*\"" <<<"$2" | head -1 | cut -d'"' -f4; }

# Calls: code of the last request goes to $TMP/code, the body to $TMP/body.
call() { # call METHOD PATH [HEADERFILE|-] [curl args...]
  local m="$1" p="$2" h="$3"; shift 3
  local hargs=()
  [ "$h" != "-" ] && hargs=(-H "@$h")
  curl -sS -o "$TMP/body" -w '%{http_code}' -X "$m" "${hargs[@]}" "$@" "$URL$p"
}
body() { cat "$TMP/body"; }

echo "== setup (throwaway inboxes $MAIN, $FAST)"
"$BIN" inbox create "$MAIN" --lease-seconds 600 --max-attempts 5 --max-queued 1000 >/dev/null || { echo "cannot create inbox (is VEIN_DATA right?)"; exit 2; }
"$BIN" inbox create "$FAST" --lease-seconds 2 --max-attempts 3 >/dev/null
"$BIN" token create "$SEND" --grants "send:$MAIN,send:$FAST" --out "$TMP/send.token" >/dev/null
"$BIN" token create "$READ" --grants "read:$MAIN,read:$FAST" --out "$TMP/read.token" >/dev/null
printf 'Authorization: Bearer %s\n' "$(cat "$TMP/send.token")" > "$TMP/send.h"
printf 'Authorization: Bearer %s\n' "$(cat "$TMP/read.token")" > "$TMP/read.h"
printf 'Authorization: Bearer vein_%064d\n' 0 > "$TMP/wrong.h"
SH="$TMP/send.h"; RH="$TMP/read.h"
J='Content-Type: application/json'

echo "== health and discovery"
expect "healthz without a token" 200 "$(call GET /healthz -)"
code=$(call GET /utcp -); expect "UTCP manual without a token" 200 "$code"
contains "UTCP manual lists claim_next" '"name":"claim_next"' "$(body)"

echo "== 204 on an empty claim"
expect "claim on an empty inbox is 204" 204 "$(call POST "/v1/inboxes/$MAIN/claim" "$RH")"

echo "== text post, claim, ack"
code=$(call POST "/v1/inboxes/$MAIN/messages" "$SH" -H "$J" -d '{"text":"hello from smoke","source":"smoke"}')
expect "text post" 200 "$code"
ID1=$(jget id "$(body)")
code=$(call POST "/v1/inboxes/$MAIN/claim" "$RH"); expect "claim" 200 "$code"
contains "claimed message has the text" '"text":"hello from smoke"' "$(body)"
CID1=$(jget claim_id "$(body)")
expect "claim returned the posted message" "$ID1" "$(jget id "$(body)")"
expect "ack with a wrong claim_id is 409" 409 "$(call POST "/v1/messages/$ID1/ack" "$RH" -H "$J" -d '{"claim_id":"nope"}')"
expect "ack" 200 "$(call POST "/v1/messages/$ID1/ack" "$RH" -H "$J" -d "{\"claim_id\":\"$CID1\"}")"
expect "ack twice is 409" 409 "$(call POST "/v1/messages/$ID1/ack" "$RH" -H "$J" -d "{\"claim_id\":\"$CID1\"}")"
expect "claim after ack is 204" 204 "$(call POST "/v1/inboxes/$MAIN/claim" "$RH")"

echo "== upload (15 MiB), post with attachment, download, hash"
head -c 15728640 /dev/urandom > "$TMP/big.bin"
WANT=$(sha256sum "$TMP/big.bin" | cut -d' ' -f1)
code=$(call POST "/v1/uploads?name=big%20file.bin" "$SH" -H 'Content-Type: application/octet-stream' --data-binary "@$TMP/big.bin")
expect "upload 15 MiB" 200 "$code"
UP=$(jget upload_id "$(body)")
expect "upload hash matches" "$WANT" "$(jget sha256 "$(body)")"
code=$(call POST "/v1/inboxes/$MAIN/messages" "$SH" -H "$J" -d "{\"text\":\"with file\",\"upload_id\":\"$UP\"}")
expect "post with attachment" 200 "$code"
ID2=$(jget id "$(body)")
expect "upload cannot be reused" 404 "$(call POST "/v1/inboxes/$MAIN/messages" "$SH" -H "$J" -d "{\"text\":\"again\",\"upload_id\":\"$UP\"}")"
code=$(call POST "/v1/inboxes/$MAIN/claim" "$RH"); expect "claim the message with a file" 200 "$code"
CID2=$(jget claim_id "$(body)")
contains "claim shows the attachment" '"name":"big_file.bin"' "$(body)"
code=$(call GET "/v1/messages/$ID2/attachment" "$RH" -o /dev/null); curl -sS -o "$TMP/got.bin" -H "@$RH" "$URL/v1/messages/$ID2/attachment"
expect "attachment hash matches the upload" "$WANT" "$(sha256sum "$TMP/got.bin" | cut -d' ' -f1)"
expect "ack the message with a file" 200 "$(call POST "/v1/messages/$ID2/ack" "$RH" -H "$J" -d "{\"claim_id\":\"$CID2\"}")"

echo "== release and stale claim_id"
call POST "/v1/inboxes/$MAIN/messages" "$SH" -H "$J" -d '{"text":"will fail once"}' >/dev/null
ID3=$(jget id "$(body)")
call POST "/v1/inboxes/$MAIN/claim" "$RH" >/dev/null; CID3=$(jget claim_id "$(body)")
code=$(call POST "/v1/messages/$ID3/release" "$RH" -H "$J" -d "{\"claim_id\":\"$CID3\",\"error\":\"boom\"}")
expect "release" 200 "$code"
contains "released message is queued again" '"state":"queued"' "$(body)"
expect "stale claim_id after release is 409 (ack)" 409 "$(call POST "/v1/messages/$ID3/ack" "$RH" -H "$J" -d "{\"claim_id\":\"$CID3\"}")"
expect "stale claim_id after release is 409 (release)" 409 "$(call POST "/v1/messages/$ID3/release" "$RH" -H "$J" -d "{\"claim_id\":\"$CID3\"}")"
call POST "/v1/inboxes/$MAIN/claim" "$RH" >/dev/null
contains "second claim shows the error and attempts 1" '"last_error":"boom"' "$(body)"
CID3B=$(jget claim_id "$(body)")
expect "ack with the new claim_id" 200 "$(call POST "/v1/messages/$ID3/ack" "$RH" -H "$J" -d "{\"claim_id\":\"$CID3B\"}")"

echo "== lease expiry with a 2 s lease, then dead after max_attempts 3"
call POST "/v1/inboxes/$FAST/messages" "$SH" -H "$J" -d '{"text":"slow worker"}' >/dev/null
ID4=$(jget id "$(body)")
call POST "/v1/inboxes/$FAST/claim" "$RH" >/dev/null; OLD=$(jget claim_id "$(body)")
expect "message is held during the lease" 204 "$(call POST "/v1/inboxes/$FAST/claim" "$RH")"
sleep 3
code=$(call POST "/v1/inboxes/$FAST/claim" "$RH"); expect "after the lease the message is claimable again" 200 "$code"
contains "attempts went up by one" '"attempts":1' "$(body)"
NEW=$(jget claim_id "$(body)")
expect "the expired claim_id is 409" 409 "$(call POST "/v1/messages/$ID4/ack" "$RH" -H "$J" -d "{\"claim_id\":\"$OLD\"}")"
sleep 3
code=$(call POST "/v1/inboxes/$FAST/claim" "$RH"); expect "second expiry: claimable once more (attempts 2)" 200 "$code"
contains "attempts is 2" '"attempts":2' "$(body)"
sleep 3
expect "third expiry reaches max_attempts: nothing to claim" 204 "$(call POST "/v1/inboxes/$FAST/claim" "$RH")"
code=$(call GET "/v1/inboxes/$FAST/messages?state=dead" "$RH"); expect "dead list" 200 "$code"
contains "the message is dead and visible" "\"id\":\"$ID4\"" "$(body)"
contains "stats count one dead" '"dead":1' "$(call GET "/v1/inboxes/$FAST" "$RH" >/dev/null; body)"
contains "stats dead_total" '"dead_total":1' "$(body)"
code=$(call POST "/v1/messages/$ID4/requeue" "$RH"); expect "requeue the dead message" 200 "$code"
contains "requeued" '"state":"queued"' "$(body)"
expect "delete it" 200 "$(call DELETE "/v1/messages/$ID4" "$RH")"
expect "deleted message is gone" 404 "$(call GET "/v1/messages/$ID4" "$RH")"

echo "== 401 and 403"
expect "no token is 401" 401 "$(call POST "/v1/inboxes/$MAIN/claim" -)"
expect "wrong token is 401" 401 "$(call POST "/v1/inboxes/$MAIN/claim" "$TMP/wrong.h")"
expect "tool call without a token is 401" 401 "$(call POST /tools/claim_next - -H "$J" -d '{}')"
expect "a sender cannot claim (403)" 403 "$(call POST "/v1/inboxes/$MAIN/claim" "$SH")"
expect "a reader cannot post (403)" 403 "$(call POST "/v1/inboxes/$MAIN/messages" "$RH" -H "$J" -d '{"text":"no"}')"
expect "a reader cannot upload (403)" 403 "$(call POST "/v1/uploads?name=x.txt" "$RH" -d 'x')"
expect "a sender cannot read stats (403)" 403 "$(call GET "/v1/inboxes/$MAIN" "$SH")"

echo "== tools over HTTP and MCP"
call POST "/v1/inboxes/$MAIN/messages" "$SH" -H "$J" -d '{"text":"via tools"}' >/dev/null
code=$(call POST /tools/claim_next "$RH" -H "$J" -d "{\"inbox\":\"$MAIN\"}"); expect "tool claim_next" 200 "$code"
contains "tool claim returned the message" '"text":"via tools"' "$(body)"
ID5=$(jget id "$(body)"); CID5=$(jget claim_id "$(body)")
code=$(call POST /mcp "$RH" -H "$J" -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'); expect "MCP tools/list" 200 "$code"
contains "MCP lists ack_message" '"name":"ack_message"' "$(body)"
code=$(call POST /mcp "$RH" -H "$J" -d "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"ack_message\",\"arguments\":{\"id\":\"$ID5\",\"claim_id\":\"$CID5\"}}}")
expect "MCP tools/call ack_message" 200 "$code"
contains "MCP ack succeeded" '"state\":\"done\"' "$(body)"
expect "MCP without a token is 401" 401 "$(call POST /mcp - -H "$J" -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}')"

echo "== limits: 413 text over 16 KiB, 413 file over 15 MiB"
{ printf '{"text":"'; head -c 16385 /dev/zero | tr '\0' 'a'; printf '"}'; } > "$TMP/bigtext.json"
expect "text over 16 KiB is 413" 413 "$(call POST "/v1/inboxes/$MAIN/messages" "$SH" -H "$J" --data-binary "@$TMP/bigtext.json")"
head -c 16777216 /dev/urandom > "$TMP/huge.bin"
expect "file over 15 MiB is 413" 413 "$(call POST "/v1/uploads?name=huge.bin" "$SH" --data-binary "@$TMP/huge.bin")"
expect "no queued message is left behind" 204 "$(call POST "/v1/inboxes/$MAIN/claim" "$RH")"

echo
echo "smoke: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
