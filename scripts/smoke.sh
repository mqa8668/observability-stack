#!/usr/bin/env bash
# API-level assertions for the running lite stack. Used by `make smoke` and CI.
# Needs: docker compose, curl, python3 on the host. Internal services (Tempo, Loki) are reached through the toolbox container.
set -euo pipefail
cd "$(dirname "$0")/.."
DOCKER=${DOCKER:-docker}
COMPOSE="$DOCKER compose --progress quiet ${COMPOSE_EXTRA:-} --profile lite --profile tools"
PROM=${PROM:-http://localhost:9090}
AM=${AM:-http://localhost:9093}
SINK=${SINK:-http://localhost:9095}

fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }
tb() { $COMPOSE run --rm -T toolbox -fsS --max-time 10 "$@"; }
pq() { curl -fsS -G "$PROM/api/v1/query" --data-urlencode "query=$1"; }
py() { python3 -c "$1"; }

# 0. Tempo and Loki answer (they have no healthcheck in their images)
for url in http://tempo:3200/ready http://loki:3100/ready; do
  for _ in $(seq 1 30); do tb "$url" >/dev/null 2>&1 && break; sleep 3; done
  tb "$url" >/dev/null 2>&1 && ok "$url" || bad "$url not ready"
done

# 1. every scrape target is up
down=$(curl -fsS "$PROM/api/v1/targets" | py 'import sys,json
t=json.load(sys.stdin)["data"]["activeTargets"]
print(",".join(x["labels"]["job"] for x in t if x["health"]!="up"))')
[ -z "$down" ] && ok "all scrape targets up" || bad "targets down: $down"

# 2. traffic flows: storefront server-span count increases
q='sum(traces_span_metrics_calls_total{service_name="storefront",span_kind="SPAN_KIND_SERVER"})'
a=$(pq "$q" | py 'import sys,json; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else 0)')
sleep 30
b=$(pq "$q" | py 'import sys,json; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else 0)')
py "import sys; sys.exit(0 if float('$b')>float('$a') else 1)" && ok "spanmetrics increasing ($a -> $b)" || bad "no traffic in spanmetrics ($a -> $b)"

# 3. a trace spans >= 3 services
best=0
for id in $(tb "http://tempo:3200/api/search?limit=10&q=%7B%20resource.service.name%3D%22storefront%22%20%7D" | py 'import sys,json; print(" ".join(t["traceID"] for t in json.load(sys.stdin).get("traces",[])))'); do
  c=$(tb "http://tempo:3200/api/traces/$id" | py '
import sys,json
d=json.load(sys.stdin)
s=set()
for b in d.get("batches",d.get("resourceSpans",[])):
    for a in b["resource"]["attributes"]:
        if a["key"]=="service.name": s.add(a["value"]["stringValue"])
print(len(s))')
  [ "$c" -gt "$best" ] && best=$c
done
[ "$best" -ge 3 ] && ok "tempo trace across $best services" || bad "no trace with >=3 services (best $best)"

# 4. exemplars on storefront duration
now=$(date +%s)
ex=$(curl -fsS -G "$PROM/api/v1/query_exemplars" --data-urlencode 'query=traces_span_metrics_duration_milliseconds_bucket{service_name="storefront"}' --data-urlencode "start=$((now-300))" --data-urlencode "end=$now" | py 'import sys,json; print(sum(len(s["exemplars"]) for s in json.load(sys.stdin)["data"]))')
[ "$ex" -ge 1 ] && ok "exemplars: $ex" || bad "no exemplars"

# 5. loki has storefront lines with trace ids
lk=$(tb -G "http://loki:3100/loki/api/v1/query_range" --data-urlencode 'query={service_name="storefront"} | trace_id != ""' --data-urlencode "start=$(( (now-600) ))000000000" --data-urlencode 'limit=5' | py 'import sys,json; print(sum(len(s["values"]) for s in json.load(sys.stdin)["data"]["result"]))')
[ "$lk" -ge 1 ] && ok "loki lines with trace_id: $lk" || bad "no loki lines with trace_id"

# 6. alert path: Watchdog reached the sink, and a synthetic page alert is routed
curl -fsS "$SINK/alerts?alertname=Watchdog" | py 'import sys,json; sys.exit(0 if json.load(sys.stdin) else 1)' && ok "Watchdog reached alert-sink" || bad "Watchdog not at alert-sink"
curl -fsS -X POST "$AM/api/v2/alerts" -H 'Content-Type: application/json' -d '[{"labels":{"alertname":"SmokeSynthetic","severity":"page","synthetic":"true"},"annotations":{"summary":"synthetic"}}]' >/dev/null
for _ in $(seq 1 20); do
  curl -fsS "$SINK/alerts?alertname=SmokeSynthetic" | py 'import sys,json; sys.exit(0 if json.load(sys.stdin) else 1)' && { ok "synthetic page alert delivered"; break; }
  sleep 3
done || true
curl -fsS "$SINK/alerts?alertname=SmokeSynthetic" | py 'import sys,json; sys.exit(0 if json.load(sys.stdin) else 1)' || bad "synthetic alert not delivered"

# 7. edge (only when the stack runs with the edge overlay): TLS, redirect, allowlist, trace context, rate limit, logs, exporter
if $COMPOSE ps --services --status running 2>/dev/null | grep -qx haproxy; then
  E=https://haproxy:8443
  code() { $COMPOSE run --rm -T toolbox -sk -o /dev/null -w '%{http_code}' "$@" 2>/dev/null; }
  hdr() { $COMPOSE run --rm -T toolbox -sk -D - -o /dev/null "$@" 2>/dev/null | tr -d '\r'; }
  h=$(hdr -H 'traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01' "$E/api/products/1")
  rid=$(sed -n 's/^[Xx]-[Rr]equest-[Ii][Dd]: //p' <<<"$h")
  grep -q '^HTTP/[0-9.]* 200' <<<"$h" && [[ "$rid" =~ ^[0-9a-f]{32}$ ]] && ok "edge: 200 over TLS with request id $rid" || bad "edge: no 200 with a 32 hex X-Request-ID"
  [ "$rid" != 4bf92f3577b34da6a3ce929d0e0e4736 ] && ok "edge: client traceparent replaced" || bad "edge: client traceparent was trusted"
  [ "$(code "$E/admin")" = 404 ] && ok "edge: unrouted path is 404" || bad "edge: /admin not 404"
  [ "$(code http://haproxy:8088/api/products/1)" = 308 ] && ok "edge: plain HTTP redirects" || bad "edge: no redirect on 8088"
  for _ in $(seq 1 20); do
    n=$(tb -G http://haproxy:8405/metrics 2>/dev/null | grep -c '^haproxy_frontend_http_responses_total{proxy="edge"' || true)
    [ "$n" -ge 1 ] && break; sleep 3
  done
  [ "${n:-0}" -ge 1 ] && ok "edge: exporter has frontend series" || bad "edge: exporter has no edge series"
  up=$(pq 'up{job="haproxy"}' | py 'import sys,json; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else 0)')
  [ "$up" = 1 ] && ok "edge: prometheus scrapes haproxy" || bad "edge: haproxy target not up"
  lk=$(tb -G "http://loki:3100/loki/api/v1/query_range" --data-urlencode "query={service_name=\"haproxy\"} | trace_id = \"$rid\"" --data-urlencode "start=$(( $(date +%s)-600 ))000000000" --data-urlencode 'limit=5' | py 'import sys,json; print(sum(len(s["values"]) for s in json.load(sys.stdin)["data"]["result"]))')
  [ "$lk" -ge 1 ] && ok "edge: haproxy log line in loki for $rid" || bad "edge: no loki line for $rid"
  # WAF: attacks are blocked with a request id, clean traffic and a plain-English gift note pass, the verdict is counted
  w=$(hdr "$E/api/products/1?id=1%27%20OR%20%271%27=%271%27%20UNION%20SELECT%20NULL--")
  wrid=$(sed -n 's/^[Xx]-[Rr]equest-[Ii][Dd]: //p' <<<"$w")
  grep -q '^HTTP/[0-9.]* 403' <<<"$w" && [[ "$wrid" =~ ^[0-9a-f]{32}$ ]] && ok "edge: SQLi in the query string is blocked (403, id $wrid)" || bad "edge: SQLi was not blocked"
  [ "$(code -X POST -H 'Content-Type: application/json' -d '{"product_id":1,"quantity":1,"gift_note":"<script>alert(1)</script>"}' "$E/api/orders")" = 403 ] && ok "edge: XSS in a JSON field is blocked" || bad "edge: JSON body XSS not blocked"
  c=$(code -X POST -H 'Content-Type: application/json' -d '{"product_id":1,"quantity":1,"gift_note":"Happy birthday, hope you enjoy it"}' "$E/api/orders")
  { [ "$c" = 201 ] || [ "$c" = 409 ]; } && ok "edge: clean order with a gift note passes ($c)" || bad "edge: clean order got $c"
  for _ in $(seq 1 12); do
    wb=$(pq 'sum(e2t_waf_requests_total{action="blocked"})' | py 'import sys,json; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else 0)')
    [ "${wb%.*}" -ge 1 ] 2>/dev/null && break; sleep 5
  done
  [ "${wb%.*}" -ge 1 ] 2>/dev/null && ok "edge: e2t_waf_requests_total counts the blocks" || bad "edge: no WAF block metric in prometheus"
  # IDS: a sensitive-file probe on the cleartext port raises local sid 9000003, in Loki and as a metric; stats keep flowing
  code http://haproxy:8088/.env >/dev/null
  for _ in $(seq 1 12); do
    ia=$(pq 'sum(e2t_ids_custom_alerts_total{sid="9000003"})' | py 'import sys,json; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else 0)')
    [ "${ia%.*}" -ge 1 ] 2>/dev/null && break; sleep 5
  done
  [ "${ia%.*}" -ge 1 ] 2>/dev/null && ok "edge: suricata sid 9000003 counted in prometheus" || bad "edge: no IDS alert metric (is suricata healthy?)"
  il=$(tb -G "http://loki:3100/loki/api/v1/query_range" --data-urlencode 'query={service_name="suricata",event_type="alert"} | signature_id = "9000003"' --data-urlencode "start=$(( $(date +%s)-600 ))000000000" --data-urlencode 'limit=5' | py 'import sys,json; print(sum(len(s["values"]) for s in json.load(sys.stdin)["data"]["result"]))')
  [ "$il" -ge 1 ] && ok "edge: suricata alert line in loki" || bad "edge: no suricata alert in loki"
  ss=$(pq 'sum(increase(e2t_suricata_stats_events_total[5m]))' | py 'import sys,json; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else 0)')
  [ "${ss%.*}" -ge 1 ] 2>/dev/null && ok "edge: suricata stats events flowing" || bad "edge: no suricata stats events in 5 minutes"
  # last, because it uses up this client's rate budget: 70 requests in a burst must hit the 429 limit
  r=$($COMPOSE run --rm -T toolbox -sk -o /dev/null -w '%{http_code}\n' "$E/api/products/[1-70]" 2>/dev/null | grep -c 429 || true)
  [ "$r" -ge 1 ] && ok "edge: rate limit returned $r x 429" || bad "edge: no 429 after a burst of 70"
fi

exit $fail
