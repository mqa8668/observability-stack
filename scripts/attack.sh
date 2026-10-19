#!/usr/bin/env bash
# usage: attack.sh run <sqli|xss|recon|fp> | demo | reset
# run:   one scenario from the attacker container against the running edge stack, then follow the alert to the
#        request id, the log lines and the rule. Exits 1 if the expected alert does not arrive.
# demo:  the stack is already up in edge mode (make demo-edge does that). Baseline load, then sqli, xss and recon.
# reset: back to PL1 blocking, no walkthrough exclusion, k6 without gift notes, attacker stopped.
# Run it on the Docker host: the false positive walkthrough writes files that the agent container bind-mounts.
set -euo pipefail
cd "$(dirname "$0")/.."

DOCKER=${DOCKER:-docker}
case "${COMPOSE_EXTRA:-}" in
  *compose.edge.yaml*) ;;
  *) COMPOSE_EXTRA="${COMPOSE_EXTRA:--f compose.yaml} -f compose.edge.yaml --profile edge" ;;
esac
# shellcheck disable=SC2086
COMPOSE="$DOCKER compose $COMPOSE_EXTRA --progress quiet --profile lite --profile tools"
PROM=${PROM:-http://localhost:9090}
SINK=${SINK:-http://localhost:9095}
GRAFANA=${GRAFANA:-http://localhost:3000}
BASELINE_SECONDS=${BASELINE_SECONDS:-60}
ALERT_TIMEOUT=${ALERT_TIMEOUT:-240}
RESOLVE_TIMEOUT=${RESOLVE_TIMEOUT:-1200}
RUNTIME=edge/coraza-spoa/runtime
PREPARED=edge/coraza-spoa/prepared
FAILED=()

b() { printf '\033[1m%s\033[0m\n' "$*"; }
step() { printf '\n'; b "$1"; }
tb() { $COMPOSE run --rm -T toolbox -fsS --max-time 10 "$@"; }
urlenc() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }
explore() { # explore <loki|tempo> <logql | trace id>
  local q pane
  q=${2//\"/\\\"}
  if [ "$1" = tempo ]; then
    pane="{\"a\":{\"datasource\":\"tempo\",\"queries\":[{\"refId\":\"A\",\"datasource\":{\"type\":\"tempo\",\"uid\":\"tempo\"},\"queryType\":\"traceql\",\"query\":\"$q\"}]}}"
  else
    pane="{\"a\":{\"datasource\":\"loki\",\"queries\":[{\"refId\":\"A\",\"datasource\":{\"type\":\"loki\",\"uid\":\"loki\"},\"expr\":\"$q\",\"queryType\":\"range\"}],\"range\":{\"from\":\"now-1h\",\"to\":\"now\"}}}"
  fi
  echo "$GRAFANA/explore?schemaVersion=1&panes=$(urlenc "$pane")"
}

progress() { # a rewritten line on a terminal, one line every 30 s in a log
  if [ -t 1 ]; then printf '\r  %s   ' "$1"; elif [ $((SECONDS % 30)) -lt 5 ]; then echo "  $1"; fi
}

# ---- alert-sink helpers -------------------------------------------------------------------------------------------
# All of them take the alert name and an optional label=value filter.
SINK_PY='
import sys, json, re
def norm(s):
    m = re.match(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(.*)$", s)
    return m.group(1) + ((m.group(2) or ".") + "000000000")[:10] + m.group(3)
mode, name, kv, mark = sys.argv[1:5]
rows = json.load(sys.stdin) or []
rows = [r for r in rows if not name or r["labels"].get("alertname") == name]
if kv:
    k, v = kv.split("=", 1)
    rows = [r for r in rows if r["labels"].get(k) == v]
if mode == "mark":
    print(max([norm(r["receivedAt"]) for r in rows] or ["0"]))
    sys.exit()
if not rows:
    print("none"); sys.exit()
r = max(rows, key=lambda r: norm(r["receivedAt"]))
if mode == "state":
    print(r["status"], "fresh" if norm(r["receivedAt"]) > mark else "old")
elif mode == "text":
    print(r.get("text", ""))
else:
    print(r["annotations"].get(mode, ""))
'
sink_py() { curl -fsS "$SINK/alerts" | python3 -c "$SINK_PY" "$@"; }
sink_mark() { sink_py mark "" "" 0; }
sink_state() { sink_py state "$1" "$2" "$3"; } # alertname kv mark -> "firing fresh" | "resolved old" | none

# wait_alert <alertname> <kv> <mark> <preexisting-firing 0|1> -> 0 once a firing notification for this run exists
wait_alert() {
  local t0=$SECONDS st
  while :; do
    st=$(sink_state "$1" "$2" "$3")
    case "$st" in
      "firing fresh") return 0 ;;
      "firing old") [ "$4" = 1 ] && return 0 ;;
    esac
    progress "waiting for $1${2:+ ($2)}: $((SECONDS - t0)) s"
    [ $((SECONDS - t0)) -ge "$ALERT_TIMEOUT" ] && return 1
    sleep 5
  done
}
was_firing() { [ "$(sink_state "$1" "$2" "$3" | cut -d' ' -f1)" = firing ]; }

# ---- Loki helpers -------------------------------------------------------------------------------------------------
loki() { # loki <logql> -> one log line per output line
  tb -G --data-urlencode "query=$1" --data-urlencode limit=100 \
    --data-urlencode "start=$(( $(date +%s) - 3600 ))000000000" http://loki:3100/loki/api/v1/query_range 2>/dev/null |
    python3 -c '
import sys, json
# Loki can answer with nothing, or with a non-JSON error body, while it is busy or starting. Print nothing then, and let loki_wait retry.
try:
    result = json.load(sys.stdin)["data"]["result"]
except (ValueError, KeyError, TypeError):
    sys.exit(0)
for s in result:
    for _, line in s["values"]:
        print(line.replace("\n", " "))'
}
loki_wait() { # loki_wait <logql> -> prints lines once there is at least one (up to 60 s)
  local out
  for _ in $(seq 1 12); do
    out=$(loki "$1" || true)
    [ -n "$out" ] && { echo "$out"; return 0; }
    sleep 5
  done
  return 1
}

stack_check() {
  $COMPOSE ps --status running --services 2>/dev/null | grep -qx haproxy ||
    { echo "The edge stack is not running. Start it with:  make up PROFILE=edge" >&2; exit 1; }
}
wait_edge_ready() { # the HAProxy health endpoint answers 200 only while the WAF agent is up
  for _ in $(seq 1 30); do
    [ "$(tb -o /dev/null -w '%{http_code}' http://haproxy:8405/healthz 2>/dev/null || true)" = 200 ] && return 0
    sleep 2
  done
  echo "the edge is not ready (WAF agent down?). Try: make ps" >&2
  return 1
}

# ---- scenarios ----------------------------------------------------------------------------------------------------
attacker() { # attacker <scenario> -> prints the output, sets REQ_ID to the first blocked request id
  local out
  out=$(mktemp)
  $COMPOSE build attacker >/dev/null
  $COMPOSE run --rm -T attacker "$1" | tee "$out" | grep -v '^E2T_REQUEST_ID'
  REQ_ID=$(sed -n 's/^E2T_REQUEST_ID //p' "$out" | head -1)
  ATT_OUT=$(grep -v '^E2T_REQUEST_ID' "$out")
  rm -f "$out"
}

show_alert() { # show_alert <alertname> <kv>: the notification text and the links it carries
  local name=$1 kv=$2 key
  echo
  b "$name reached the sink. This is what Telegram (or any chat) shows:"
  echo
  sink_py text "$name" "$kv" 0 | sed -n '1,/^$/p' | sed 's/^/    /'
  for key in dashboard_url logs_url runbook_url; do
    printf '  %-14s %s\n' "${key%_url}" "$(sink_py "$key" "$name" "$kv" 0 | cut -c1-200)"
  done
}

show_request() { # show_request <request id> <expected rule prefix>: from the id to the HAProxy and Coraza log lines
  local id=$1 prefix=$2 hap cor rules
  hap=$(loki_wait "{service_name=\"haproxy\"} | json | trace_id=\"$id\"" | head -1 || true)
  cor=$(loki_wait "{service_name=\"coraza-spoa\"} |= \"$id\"" || true)
  rules=$(printf '%s\n' "$hap" | python3 -c '
import sys, json
for l in sys.stdin:
    try: print(json.loads(l).get("waf_rules", ""))
    except ValueError: pass' | head -1)
  echo
  b "The request id $id in the logs"
  echo "  HAProxy line:  ${hap:-not found}" | cut -c1-260
  echo "  Coraza lines:  $(printf '%s\n' "$cor" | grep -c . || true)   rule ids on the HAProxy line: ${rules:-none}"
  echo "  Logs of the id: $(explore loki "{service_name=~\".+\"} | trace_id=\"$id\"")"
  if [ -n "$prefix" ] && ! grep -q "$prefix" <<<"$rules"; then
    echo "expected a $prefix rule on request $id, got: ${rules:-none}" >&2
    return 1
  fi
}

run_web_attack() { # run_web_attack <scenario> <family> <rule prefix>
  local mark pre
  mark=$(sink_mark)
  was_firing WafAttackBlocked "family=$2" "$mark" && pre=1 || pre=0
  step "Attack: $1"
  attacker "$1"
  [ -n "${REQ_ID:-}" ] || { echo "No request was blocked. Is the edge in blocking mode?  make attack-reset" >&2; return 1; }
  echo
  echo "First blocked request: $REQ_ID"
  step "Alert: WafAttackBlocked (family $2)"
  wait_alert WafAttackBlocked "family=$2" "$mark" "$pre" || { echo "WafAttackBlocked ($2) did not fire in ${ALERT_TIMEOUT}s. See $PROM/alerts" >&2; return 1; }
  show_alert WafAttackBlocked "family=$2"
  show_request "$REQ_ID" "$3"
  echo "  WAF panel:     $GRAFANA/d/e2t-edge?var-family=$2&from=now-30m&to=now&refresh=10s"
}

run_recon() {
  local mark pre
  mark=$(sink_mark)
  was_firing IdsReconDetected "" "$mark" && pre=1 || pre=0
  step "Attack: recon"
  attacker recon
  step "Alert: IdsReconDetected"
  wait_alert IdsReconDetected "" "$mark" "$pre" || { echo "IdsReconDetected did not fire in ${ALERT_TIMEOUT}s. See $PROM/alerts" >&2; return 1; }
  show_alert IdsReconDetected ""
  echo
  b "Suricata eve alerts in Loki"
  local lines sids
  lines=$(loki_wait '{service_name="suricata"} |= `"event_type":"alert"` | json | alert_signature_id=~"900000[1-4]"' || true)
  sids=$(printf '%s\n' "$lines" | grep -oE '"signature_id": ?900000[1-4]' | grep -oE '900000[1-4]' | sort -u | tr '\n' ' ')
  echo "  local sids seen: ${sids:-none}"
  echo "  Eve lines:     $(explore loki '{service_name="suricata"} |= `"event_type":"alert"` | json | alert_signature_id=~"900000[1-4]"')"
  echo "  IDS panel:     $GRAFANA/d/e2t-edge?from=now-30m&to=now&refresh=10s"
  for s in 9000001 9000002 9000003; do
    grep -q "$s" <<<"$sids" || { echo "sid $s was not seen in the eve log" >&2; return 1; }
  done
}

# ---- false positive walkthrough -----------------------------------------------------------------------------------
reload_agent() { $COMPOSE restart coraza-spoa >/dev/null && wait_edge_ready; }

run_fp() {
  local mark pre id line rules ftw
  mark=$(sink_mark)
  was_firing WafGoodTrafficBlocked "" "$mark" && pre=1 || pre=0

  step "1. Raise blocking to paranoia level 2 (restart of the WAF agent, no rebuild)"
  cp "$PREPARED/blocking-pl2.conf" "$RUNTIME/blocking-pl.conf"
  : > "$RUNTIME/fp-active"
  reload_agent
  echo "Rules of PL2 now block, not only score. The same agent image, one more file: $PREPARED/blocking-pl2.conf"

  step "2. k6 starts sending orders with gift notes"
  E2T_GIFT_NOTES=1 $COMPOSE up -d --force-recreate --no-deps k6 >/dev/null
  echo "About a third of the gift notes read: Happy birthday -- love, Dad"

  step "3. WafGoodTrafficBlocked pages"
  wait_alert WafGoodTrafficBlocked "" "$mark" "$pre" || { echo "WafGoodTrafficBlocked did not fire in ${ALERT_TIMEOUT}s" >&2; return 1; }
  show_alert WafGoodTrafficBlocked ""
  line=$(loki_wait '{service_name="haproxy"} | json | waf_action="blocked" | known_good="1"' | head -1 || true)
  id=$(printf '%s\n' "$line" | python3 -c '
import sys, json
for l in sys.stdin:
    try: print(json.loads(l).get("trace_id", ""))
    except ValueError: pass' | head -1)
  [ -n "$id" ] || { echo "no blocked k6 request found in Loki" >&2; return 1; }
  echo
  echo "Request id from a 403 that k6 received: $id"

  step "4. Follow docs/runbooks/waf-false-positive.md: id -> rule -> parameter -> is it legitimate?"
  echo "  a. Loki, HAProxy side:  {service_name=\"haproxy\"} | json | waf_action=\"blocked\" | known_good=\"1\""
  show_request "$id" 942 || true
  rules=$(loki "{service_name=\"coraza-spoa\"} |= \"$id\"" | grep -oE '"(id|rule_id)": ?[0-9]+|ARGS:[A-Za-z_.]+|ARGS_NAMES:[A-Za-z_.]+' | sort -u | tr '\n' ' ' || true)
  echo "  b. Coraza audit line for the id, rule ids and matched arguments: ${rules:-not found}"
  echo "  c. The matched argument is the gift note of an order from the k6 load generator, text: a birthday greeting."
  echo "     A double dash is not an SQL comment here. Verdict: false positive on rule 942440, parameter gift_note."

  step "5. Apply the prepared exclusion, with its go-ftw tests first"
  echo "  $PREPARED/gift-note-942440.conf: rule 942440, route POST /api/orders, parameter json.gift_note only."
  ftw=$(tests/waf/run.sh fp 2>&1) || { printf '%s\n' "$ftw" | tail -15; echo "the go-ftw walkthrough suite failed, exclusion not applied" >&2; return 1; }
  printf '%s\n' "$ftw" | grep -E 'run [0-9]+ total|successful' | sed 's/^/  go-ftw: /'
  cp "$PREPARED/gift-note-942440.conf" "$RUNTIME/exclusions.conf"
  reload_agent
  echo "  Exclusion loaded. Attacker check, same field:"
  attacker fp-check
  grep -qE '^fp-ok +1/3 +[0-9]+ ' <<<"$ATT_OUT" && ! grep -qE '^fp-ok +1/3 +403' <<<"$ATT_OUT" &&
    [ "$(grep -cE '^fp-atk +[23]/3 +403' <<<"$ATT_OUT")" = 2 ] ||
    { echo "after the exclusion the note must pass and both attacks must stay blocked" >&2; return 1; }
  echo
  echo "  Gift note passes, attacks in gift_note are still blocked."

  step "6. Wait for k6 blocks to stop and the page to resolve"
  echo "  Dashboard: $GRAFANA/d/e2t-edge?var-family=All&from=now-30m&to=now&refresh=10s  (k6 blocks drop to zero, attack blocks continue)"
  if [ "${FP_WAIT_RESOLVE:-1}" = 0 ]; then
    echo "  Not waiting (FP_WAIT_RESOLVE=0). The alert resolves about 11 minutes after the last block: $SINK/alerts?alertname=WafGoodTrafficBlocked"
    return 0
  fi
  echo "  The alert looks at the last 10 minutes, so it resolves about 11 minutes after the exclusion is loaded."
  local t0=$SECONDS st
  while :; do
    st=$(sink_state WafGoodTrafficBlocked "" "$mark")
    [ "$st" = "resolved fresh" ] && break
    progress "$((SECONDS - t0)) s"
    [ $((SECONDS - t0)) -ge "$RESOLVE_TIMEOUT" ] && { echo "WafGoodTrafficBlocked did not resolve in ${RESOLVE_TIMEOUT}s" >&2; return 1; }
    sleep 10
  done
  [ -t 1 ] && printf '\n'
  b "Resolved after $((SECONDS - t0)) s. Clean up with: make attack-reset"
}

# ---- reset --------------------------------------------------------------------------------------------------------
reset() {
  local changed=0
  if [ -n "$(find "$RUNTIME" -type f ! -name .gitignore 2>/dev/null)" ]; then
    find "$RUNTIME" -type f ! -name .gitignore -delete
    changed=1
  fi
  if $COMPOSE ps --status running --services 2>/dev/null | grep -qx coraza-spoa; then
    if [ "$changed" = 1 ]; then reload_agent; echo "WAF agent restarted: PL1 blocking, no walkthrough exclusion."; fi
    if $COMPOSE ps --status running --services 2>/dev/null | grep -qx k6 &&
       [ "$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$($COMPOSE ps -q k6)" | grep -c '^GIFT_NOTES=1$')" = 1 ]; then
      $COMPOSE up -d --force-recreate --no-deps k6 >/dev/null
      echo "k6 recreated without gift notes."
    fi
  fi
  $COMPOSE rm -sf attacker >/dev/null 2>&1 || true
  echo "Attack state reset. Open alerts clear on their own (WafAttackBlocked after 5 minutes, WafGoodTrafficBlocked after 10)."
}

# ---- demo ---------------------------------------------------------------------------------------------------------
demo() {
  step "1. Waiting for the stack"
  for i in $(seq 1 60); do
    curl -fsS "$PROM/-/ready" >/dev/null 2>&1 && curl -fsS "$SINK/healthz" >/dev/null 2>&1 && break
    sleep 3
    [ "$i" = 60 ] && { echo "stack is not answering; try: make ps" >&2; exit 1; }
  done
  stack_check
  wait_edge_ready
  echo "Edge is up: HAProxy with the Coraza WAF and Suricata in front of the storefront. k6 sends about 5 requests per second through it."

  step "2. Baseline traffic (${BASELINE_SECONDS} s)"
  echo "Dashboard: $GRAFANA/d/e2t-edge?refresh=10s   (user admin, password in .env, or just browse as anonymous viewer)"
  for ((s = 0; s < BASELINE_SECONDS; s += 10)); do
    progress "$s / $BASELINE_SECONDS s"
    sleep 10
  done
  [ -t 1 ] && printf '\n'

  step "3. Three attacks from the attacker container, one after the other"
  echo "SQL injection in the path, script tags in an order's gift note, then reconnaissance. Each one ends with an alert."
  run_web_attack sqli sqli 942 || FAILED+=(sqli)
  run_web_attack xss xss 941 || FAILED+=(xss)
  run_recon || FAILED+=(recon)

  step "4. A clean request carries the same id into the trace"
  clean_trace || FAILED+=(trace)

  step "Summary"
  for a in "WafAttackBlocked family=sqli" "WafAttackBlocked family=xss" "IdsReconDetected "; do
    # shellcheck disable=SC2086
    set -- $a
    printf '  %-20s %-12s %s\n' "$1" "${2:-}" "$(sink_state "$1" "${2:-}" 0 | cut -d' ' -f1)"
  done
  echo "  Edge dashboard:  $GRAFANA/d/e2t-edge?from=now-30m&to=now&refresh=10s"
  echo "  Overview:        $GRAFANA/d/e2t-overview?from=now-30m&to=now&refresh=10s"
  echo "  Alerts:          $SINK/alerts     Alertmanager: http://localhost:9093"
  echo "  Runbooks:        docs/runbooks/waf-attack-blocked.md, docs/runbooks/ids-alert-triage.md"
  if [ ${#FAILED[@]} -gt 0 ]; then echo "FAILED: ${FAILED[*]}" >&2; exit 1; fi
}

clean_trace() { # an allowed request: edge -> storefront -> catalog, one id, one trace in Tempo
  local rid out
  out=$(tb -k -D - -o /dev/null https://haproxy:8443/api/products/1 | tr -d '\r')
  rid=$(sed -n 's/^[Xx]-[Rr]equest-[Ii][Dd]: //p' <<<"$out" | head -1)
  [ -n "$rid" ] || { echo "no X-Request-ID on a clean request" >&2; return 1; }
  echo "Clean request, X-Request-ID $rid. Blocked requests never reach the app, so only allowed ones have a trace."
  local n=0
  for _ in $(seq 1 24); do
    n=$(tb "http://tempo:3200/api/traces/$rid" 2>/dev/null | python3 -c '
import sys, json
print(sum(len(ss["spans"]) for b in json.load(sys.stdin).get("batches", []) for ss in b["scopeSpans"]))' 2>/dev/null || echo 0)
    [ "$n" -gt 0 ] && break
    sleep 5
  done
  [ "$n" -gt 0 ] || { echo "trace $rid did not arrive in Tempo" >&2; return 1; }
  echo "  Tempo has $n spans for the id."
  echo "  Trace in Tempo:    $(explore tempo "$rid")"
  echo "  Logs of the trace: $(explore loki "{service_name=~\".+\"} | trace_id=\"$rid\"")"
}

case "${1:-}" in
  run)
    stack_check
    case "${2:-}" in
      sqli) run_web_attack sqli sqli 942 ;;
      xss) run_web_attack xss xss 941 ;;
      recon) run_recon ;;
      fp) run_fp ;;
      *) echo "usage: make attack SCENARIO=sqli|xss|recon|fp" >&2; exit 2 ;;
    esac ;;
  demo) demo ;;
  reset) reset ;;
  *) echo "usage: $0 run <sqli|xss|recon|fp> | demo | reset" >&2; exit 2 ;;
esac
