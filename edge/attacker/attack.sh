#!/bin/sh
# usage: attack sqli | xss | recon | fp-check
# Fixed payloads against the edge. Prints one line per request: scenario, number, HTTP status, X-Request-ID, what was sent.
# The last line "E2T_REQUEST_ID <id>" names the first blocked request, for scripts/attack.sh.
# Environment: EDGE_HOST (default haproxy), ATTACK_PACE (seconds between requests, default per scenario).
set -eu
HOST=${EDGE_HOST:-haproxy}
TLS="https://$HOST:8443"
CLEAR="http://$HOST:8088"
first_id=""

# req <scenario> <n>/<total> <label> <curl args...>
req() {
  sc=$1 n=$2 label=$3
  shift 3
  out=$(curl -sk --path-as-is -o /dev/null -D - --max-time 10 "$@" 2>/dev/null | tr -d '\r' || true)
  code=$(printf '%s\n' "$out" | sed -n '1s/^HTTP[^ ]* \([0-9][0-9]*\).*/\1/p')
  rid=$(printf '%s\n' "$out" | sed -n 's/^[Xx]-[Rr]equest-[Ii][Dd]: //p' | head -1)
  printf '%-6s %-6s %-4s %-32s %s\n' "$sc" "$n" "${code:-err}" "${rid:--}" "$label"
  if [ "${code:-}" = 403 ] && [ -z "$first_id" ]; then first_id=$rid; fi
}

pace() { sleep "${ATTACK_PACE:-$1}"; }

order() { # order <note-json-string>; a rarely bought product, so the stock lasts
  printf '{"product_id": 150, "quantity": 1, "gift_note": "%s"}' "$1"
}

sqli() {
  total=20
  i=1
  while [ "$i" -le "$total" ]; do
    if [ $((i % 2)) -eq 1 ]; then
      req sqli "$i/$total" "boolean tautology in a query parameter" "$TLS/api/products/1?id=1%27%20OR%20%271%27%3D%271"
    else
      req sqli "$i/$total" "UNION SELECT in a query parameter" "$TLS/api/products/1?id=1%20UNION%20SELECT%20username,password%20FROM%20users--"
    fi
    [ "$i" -lt "$total" ] && pace 3
    i=$((i + 1))
  done
}

xss() {
  total=10
  i=1
  while [ "$i" -le "$total" ]; do
    if [ $((i % 2)) -eq 1 ]; then
      note='<script>alert(document.cookie)</script>'
      label="script tag in gift_note"
    else
      note='<img src=x onerror=alert(1)>'
      label="event handler in gift_note"
    fi
    req xss "$i/$total" "$label" -X POST -H 'Content-Type: application/json' --data "$(order "$note")" "$TLS/api/orders"
    [ "$i" -lt "$total" ] && pace 2
    i=$((i + 1))
  done
}

# Three rounds, 20 s apart. Each round sweeps the ports and sends one or two probes. The alert counters are created by the first
# event, so a single burst leaves them with one sample and increase() sees nothing; spread over several scrapes, they do.
recon() {
  round=1
  while [ "$round" -le 3 ]; do
    echo "recon  round $round/3: nmap -sT, ports 1-1024 of $HOST"
    nmap -sT -Pn -n -T4 -p 1-1024 "$HOST" 2>&1 | grep -E '^Nmap done' | sed 's/^/       /'
    case $round in
      1)
        req recon "1/7" "sensitive file probe on 8088" "$CLEAR/.env"
        req recon "2/7" "scanner User-Agent on 8088" -A 'Mozilla/5.00 (Nikto/2.5.0)' "$CLEAR/" ;;
      2)
        req recon "3/7" "sensitive file probe on 8088" "$CLEAR/.git/config"
        req recon "4/7" "scanner User-Agent on 8088" -A 'sqlmap/1.8.4#stable (https://sqlmap.org)' "$CLEAR/" ;;
      3)
        req recon "5/7" "sensitive file probe on 8088" "$CLEAR/wp-login.php"
        req recon "6/7" "sensitive file probe on 8088" "$CLEAR/server-status"
        req recon "7/7" "scanner User-Agent on 8088" -A 'Nuclei - Open-source project (github.com/projectdiscovery/nuclei)' "$CLEAR/" ;;
    esac
    [ "$round" -lt 3 ] && pace 20
    round=$((round + 1))
  done
}

# After the exclusion: the walkthrough note passes, an attack in the same field is still blocked.
fp_check() {
  req fp-ok 1/3 "walkthrough note (expect: not blocked)" -X POST -H 'Content-Type: application/json' --data "$(order 'Happy birthday -- love, Dad')" "$TLS/api/orders"
  req fp-atk 2/3 "SQLi in gift_note (expect 403)" -X POST -H 'Content-Type: application/json' --data "$(order "' OR '1'='1' UNION SELECT username,password FROM users--")" "$TLS/api/orders"
  req fp-atk 3/3 "script tag in gift_note (expect 403)" -X POST -H 'Content-Type: application/json' --data "$(order '<script>alert(1)</script>')" "$TLS/api/orders"
}

case "${1:-}" in
  sqli) sqli ;;
  xss) xss ;;
  recon) recon ;;
  fp-check) fp_check ;;
  *) echo "usage: attack sqli | xss | recon | fp-check" >&2; exit 2 ;;
esac
[ -n "$first_id" ] && echo "E2T_REQUEST_ID $first_id"
exit 0
