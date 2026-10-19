# Architecture

Version 0.2, profiles `lite` and `edge`. The lite diagram is in the [README](../README.md#architecture), the edge diagram in [Edge security](../README.md#edge-security). This page explains the flows around them.

## Components

| Group | Services |
|---|---|
| Demo app | `storefront` (Elixir/Phoenix, OTel SDK), `recs` (Python/FastAPI, OTel SDK), `catalog` (Go, no SDK), `postgres`, `k6` load generator |
| Telemetry | `otel-collector`, `beyla` (eBPF, attached to `catalog`), `alloy` (log shipper), `docker-socket-proxy` |
| Storage and query | `prometheus` (OTLP receiver, exemplar storage), `tempo`, `loki` |
| Alerting | `alertmanager`, `alert-sink`, optional Telegram |
| UI and helpers | `grafana`, `postgres-exporter`, `toolbox` (tools profile) |
| Edge (profile `edge`) | `haproxy` (TLS, rate limit, trace id, SPOE client), `coraza-spoa` (OWASP CRS), `suricata` (IDS in the HAProxy network namespace), `attacker` (tools profile) |

## Request flow

`GET /api/products/:id` on `storefront` calls `catalog` (`GET /products/{id}`) and `recs` (`GET /recommendations?product_id=`) in parallel. `recs` calls `catalog` (`GET /products/popular`) and ranks the result in a custom span `recs.rank_candidates`. `POST /api/orders` calls `catalog` (`POST /reservations`), which runs a Postgres transaction with `SELECT ... FOR UPDATE`. One trace crosses Elixir, Python, Go and Postgres.

## Data flows

| Signal | Path |
|---|---|
| Traces | `storefront` and `recs` -> OTLP -> `otel-collector`. `catalog` -> Beyla (eBPF) -> OTLP -> `otel-collector`. Collector -> tail sampling -> Tempo. |
| Span metrics | Collector computes RED metrics and a service graph from spans before sampling, then sends them to Prometheus over OTLP (`/api/v1/otlp`). Exemplars carry `trace_id`. |
| App metrics | OTLP to the collector, then to Prometheus. |
| Platform metrics | Prometheus scrapes prometheus, alertmanager, otel-collector (:8888), loki, tempo, alloy, grafana, beyla (:8999), postgres-exporter and alert-sink every 15 s. |
| Logs | Containers with label `e2t.logs=true` log JSON to stdout. Alloy discovers them through the socket proxy, extracts `level` as a label and `trace_id`, `span_id` as structured metadata, and pushes to Loki. |
| Alerts | Prometheus evaluates rules every 15 s and sends to Alertmanager. Alertmanager posts webhooks to `alert-sink`, and to Telegram if configured. |

Health check spans (`/healthz`, `/readyz`) are dropped in the collector, and health access log lines are dropped in Alloy.

## Edge (profile `edge`)

```mermaid
flowchart LR
  c[client or attacker] -- "TLS 8443, HTTP 8088" --> hp
  subgraph edge[network: edge]
    hp[HAProxy<br/>mints trace id<br/>rate limit, 403]
  end
  subgraph waf[network: waf]
    cz[coraza-spoa<br/>OWASP CRS]
  end
  hp -- SPOP --> cz
  hp -- "plain HTTP + traceparent<br/>X-Request-ID" --> sf[storefront]
  su[Suricata<br/>same network namespace] -. af-packet eth0 to eth2 .-> hp
  hp -- JSON access log --> al[Alloy]
  cz -- audit log --> al
  su -- eve.json --> al
  al -- logs, security counters --> lk[Loki and Prometheus]
```

- **Request path.** The client talks TLS to HAProxy on 8443 (self-signed certificate) or plain HTTP on 8088, which answers 308 to 8443. HAProxy drops any client `traceparent`, mints a new trace id, applies the rate limit (429), asks `coraza-spoa` for a verdict over SPOP, and either answers 403 or forwards plain HTTP to `storefront` with `traceparent` and `X-Request-ID`. The id is returned on every response, including 403 and 429.
- **WAF verdict.** `waf_action` is `passed`, `scored` (a detection-level hit, allowed), `blocked` or `down` (the agent did not answer, the request went through). See [ADR-0011](adr/0011-coraza-spoa-agent.md), [ADR-0014](adr/0014-crs-paranoia-and-exclusions.md) and [ADR-0016](adr/0016-waf-fails-open.md).
- **IDS.** Suricata shares the network namespace of HAProxy and captures `eth0` (app), `eth1` (edge) and `eth2` (waf). It sees TLS metadata on the client leg and plain HTTP on the backend leg, after the WAF. See [ADR-0012](adr/0012-suricata-edge-namespace.md).
- **Networks.** `edge` is `198.18.10.0/24`, `waf` is `198.18.20.0/24` (the benchmarking range, so it cannot clash with a home network). `coraza-spoa` is only on `waf`. HAProxy is on `app`, `edge` and `waf`. k6 (which sends its load through the edge), the toolbox and the attacker join `edge`.
- **Ports** (host, `127.0.0.1` only): 8443 (TLS) and 8088 (redirect). With the edge profile, `storefront` no longer publishes 8080, so the edge is the only way in. The HAProxy exporter and `/healthz` are on 8405, internal.
- **Signals.** HAProxy writes one JSON line per request with `trace_id`, `waf_action`, `waf_score`, `waf_rules`, `Ta`, `rate_limited` and `known_good`. Coraza writes its audit log as JSON. Suricata writes `eve.json` to a shared volume that Alloy mounts read-only. Alloy turns these into the `e2t_waf_*`, `e2t_ids_*` and `e2t_suricata_*` counters ([ADR-0015](adr/0015-security-metrics-in-alloy.md)).

## Ports and networks

Two Docker networks:

- `app`: storefront, recs, catalog, postgres, postgres-exporter, k6, beyla, otel-collector, prometheus.
- `obs`: otel-collector, prometheus, tempo, loki, alloy, docker-socket-proxy, alertmanager, alert-sink, grafana.

The collector and Prometheus are on both. Postgres is only on `app`. This split is coarse. The `edge` profile adds the `edge` and `waf` networks, and network policies are planned for v0.4.

Published to the host, all bound to `127.0.0.1`:

| Port | Service |
|---|---|
| 8080 | storefront (`/api/products/1`), lite only |
| 8443, 8088 | HAProxy TLS and redirect, edge profile only |
| 3000 | Grafana |
| 9090 | Prometheus |
| 9093 | Alertmanager |
| 9095 | alert-sink (`/alerts`) |

Internal only: collector OTLP 4317 and 4318 (health 13133, own metrics 8888), Tempo 3200 and 4317, Loki 3100, Alloy 12345, Beyla metrics 8999, catalog 8081, recs 8082, chaos admin ports 9000, socket proxy 2375. Scripts reach internal ports through the `toolbox` container.

## Correlation paths

- Metric to trace: spanmetrics histograms carry exemplars. Prometheus stores them. The Grafana Prometheus datasource maps `trace_id` to Tempo (`exemplarTraceIdDestinations`).
- Trace to logs: the Tempo datasource uses `tracesToLogsV2`, filtering Loki by trace ID.
- Log to trace: the Loki datasource has a derived field on `trace_id` that opens Tempo.
- Trace to metrics and service map: Tempo `tracesToMetrics` and `serviceMap` point at Prometheus (`traces_service_graph_*`).
- Go without an SDK: `catalog` reads the incoming W3C `traceparent` header and logs that `trace_id`. Beyla continues the same trace. See [ADR-0003](adr/0003-mixed-instrumentation.md).

## Edge correlation

| Event | Where to look | Trace |
|---|---|---|
| Blocked request | HAProxy line and Coraza audit line with the same `trace_id` | None. It never reached the app ([ADR-0013](adr/0013-trace-id-minted-at-edge.md)) |
| Scored at the detection level, allowed | Same lines, plus `waf.*` attributes on the `storefront` span | Full waterfall |
| IDS alert on the backend leg | eve alert with `X-Request-ID` | Full waterfall |
| IDS alert on the client leg (scan, TLS) | eve alert, matched to HAProxy by source address and port | None |

Blocked requests have no trace because the official HAProxy 3.2 image has no OpenTelemetry filter, and Beyla's span for HAProxy does not join the minted trace. The logs are the record.

## Dashboards

| Dashboard | URL |
|---|---|
| Platform overview | http://localhost:3000/d/e2t-overview |
| SLO detail | http://localhost:3000/d/e2t-slo (`var-slo=availability` or `latency`) |
| Service drill-down | http://localhost:3000/d/e2t-service (`var-service`) |
| Beyla / eBPF | http://localhost:3000/d/e2t-beyla |
| Edge security (profile `edge`; rows Edge, WAF, IDS) | http://localhost:3000/d/e2t-edge |

## Failure modes

| Failure | What happens |
|---|---|
| Collector down | Apps log export warnings and keep serving. Traces and span metrics stop. SLO alerts go blind. `TargetDown` fires after 2 minutes. |
| Tempo down | Collector retries then drops. Metrics and logs continue. `OtelCollectorExportFailures` fires. |
| Prometheus down | No rule evaluation, so no alerts, and no `Watchdog` at the sink. |
| Alertmanager or sink down | Rules fire but nobody hears. `Watchdog` stops arriving. |
| Loki down | Alloy buffers briefly then drops. Traces and metrics continue. |
| Beyla cannot load eBPF | `catalog` produces no server spans. Everything else works. `make doctor` reports it. |
| Socket proxy down | Alloy cannot discover containers, so new logs stop. |
| Postgres down | Product reads and orders fail. `PostgresDown` pages. |
| `coraza-spoa` down | The edge fails open: requests pass unfiltered and HAProxy logs `waf_action=down`. `WafAgentDown` pages after about 2 minutes. `/healthz` on 8405 reports 503. |
| Suricata down or not capturing | No IDS alerts. `SuricataUnhealthy` fires. After recreating HAProxy alone it sees only loopback until it is recreated too. |
| Sampling drops a trace | An exemplar may point to a trace that is gone. Slow and failed traces are always kept, so incident exemplars resolve. |

## Deliberate shortcuts

- No migration framework. `db/init/*.sql` runs once when the Postgres volume is created.
- `GRAFANA_VIEWERS_CAN_EDIT` (default false, true under `make demo`) lets the anonymous viewer use Explore. Turn it off for any shared or public Grafana.
- Grafana allows an anonymous Viewer (`GRAFANA_ANONYMOUS_VIEWER=true`). This is safe only because every port binds to `127.0.0.1`. The admin password is generated and stored in `.env`.
- Beyla is the one powerful container: it has seven capabilities including SYS_ADMIN and shares the PID namespace of `catalog`. It is not privileged. See `SECURITY.md`.
- Single node for everything, local disks, no replication, no long-term storage.
- Chaos admin API is protected by a shared token in `.env`; it is internal only.
- Telegram delivery is not tested in CI.
- The edge certificate is self-signed and generated by `make up PROFILE=edge`. Use `curl -k`.
- Suricata has `NET_ADMIN`, `NET_RAW`, `SYS_NICE` and `DAC_OVERRIDE`. It is the second container with extra capabilities after Beyla.
- The WAF fails open ([ADR-0016](adr/0016-waf-fails-open.md)).
