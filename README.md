# edge-to-trace

> A runnable lab that takes a request from the edge to the exact slow span: SLO burn-rate alerts, exemplars,
> traces and logs wired together, with eBPF and SDK instrumentation side by side.

<p align="center">
  <a href="docs/media/edge-scene.mp4"><img src="docs/media/edge-hero.gif" alt="make attack SCENARIO=sqli prints a 403 and a request id for each payload, WafAttackBlocked arrives, the e2t-edge WAF row lights up, and Loki shows the HAProxy and Coraza lines with the CRS rule." width="900"></a>
</p>
<p align="center"><sub>Real footage from the edge profile: SQL injection blocked, the alert, the WAF dashboard row, the log line with the CRS rule. Click for the 35 second edge video (<a href="docs/media/edge-scene.mp4">MP4, 3 MB</a>).</sub></p>

Version 0.2 (profiles `lite` and `edge`). It runs on Docker Compose. `lite` needs about 4 GiB of memory for Docker, `edge` about 6 GiB.

## What this shows

- Alerts based on SLOs, not on raw thresholds: multi-window burn-rate rules generated from a spec and unit-tested. See [ADR-0007](docs/adr/0007-slo-with-sloth.md) and [docs/slo.md](docs/slo.md).
- One click from a latency graph to the trace to the logs of that request, using exemplars and `trace_id`. See [docs/architecture.md](docs/architecture.md).
- eBPF (Beyla) and the OpenTelemetry SDK side by side, and where each one works. See [ADR-0003](docs/adr/0003-mixed-instrumentation.md).
- A collector that computes RED metrics before sampling, so the SLO does not change when sampling does. See [ADR-0006](docs/adr/0006-otel-collector-hub.md).
- An edge you can attack: HAProxy with TLS and rate limiting, Coraza with OWASP CRS as an SPOE agent, and Suricata watching both legs. A blocked request keeps its id from the 403 to the log line to the alert. See [Edge security](#edge-security) and [ADR-0011](docs/adr/0011-coraza-spoa-agent.md).
- Every alert has a runbook, and a tested path to a notification. See [docs/runbooks/](docs/runbooks/) and [ADR-0008](docs/adr/0008-notification-path.md).

## Quick start

You need Docker with Compose v2, `make`, `openssl`, and about 4 GiB of memory for Docker.

```
git clone https://github.com/mqa8668/edge-to-trace.git
cd edge-to-trace
make demo
```

`make demo` starts the stack and walks through the chaos scenario below. `make demo-reset` undoes it.

<p align="center"><img src="docs/media/make-demo.gif" alt="Terminal output of make demo: baseline traffic, latency injected into recs, the page alert text, the slowest span and clickable links." width="900"></p>

For the edge profile, run `make up PROFILE=edge` and then `make demo-edge`. It takes about 7 minutes and ends with three security alerts in the sink. See [Edge security](#edge-security).

Other commands:

| Command | What it does |
|---|---|
| `make up` | Create `.env` with random secrets, build, start the lite profile, wait until healthy |
| `make smoke` | API-level checks: targets up, traces, exemplars, logs, alert path |
| `make up PROFILE=edge` | Same, plus HAProxy, Coraza and Suricata. Creates a self-signed certificate |
| `make attack SCENARIO=sqli` | Attack the edge from the `attacker` container. Also `xss`, `recon`, `fp` |
| `make attack-reset` | Back to blocking at PL1, remove the walkthrough exclusion |
| `make demo-edge` | Start the edge stack and run `sqli`, `xss` and `recon`, each ending in an alert |
| `make down` | Stop containers, keep data |
| `make clean` | Remove containers, volumes and local images (asks first) |
| `make doctor` | Check Docker, memory, kernel and Beyla |
| `make test`, `make lint` | Unit tests and config checks |

The Grafana admin password is in `.env`. Grafana also allows anonymous read-only access on localhost.

### Dashboards and endpoints

| What | URL |
|---|---|
| Platform overview | http://localhost:3000/d/e2t-overview |
| SLO detail (`var-slo=availability` or `latency`) | http://localhost:3000/d/e2t-slo |
| Service drill-down (`var-service`) | http://localhost:3000/d/e2t-service |
| Beyla / eBPF | http://localhost:3000/d/e2t-beyla |
| Prometheus | http://localhost:9090 |
| Alertmanager | http://localhost:9093 |
| Alert sink (received alerts) | http://localhost:9095/alerts |
| Storefront API | http://localhost:8080/api/products/1 |
| Edge security (`PROFILE=edge`) | http://localhost:3000/d/e2t-edge |
| Storefront through the edge (`PROFILE=edge`, self-signed, port 8080 is not published) | https://localhost:8443/api/products/1 |

## The scenario

The v0.1 path, from a latency fault to the slow span:

<p align="center">
  <a href="docs/media/edge-to-trace.mp4"><img src="docs/media/hero.gif" alt="A latency fault is injected into the recs service. The overview dashboard spikes, the SLO burn-rate page fires, and one click on an exemplar opens the trace in Tempo." width="900"></a>
</p>
<p align="center"><sub>Real footage from the lab: fault injected, burn-rate page, exemplar to trace. Click for the 60 second video (<a href="docs/media/edge-to-trace.mp4">MP4, 6 MB</a>).</sub></p>

1. Baseline. k6 sends 5 requests per second. The SLO dashboard is green, and `Watchdog` arrives at the alert sink every minute.
2. Run `make chaos-latency`. It adds 800 ms to 60% of calls to the `recs` service. The fault expires on its own after 15 minutes.
3. The `StorefrontLatencyBurn` page alert fires within minutes. You see it at http://localhost:9093 and http://localhost:9095/alerts (and in Telegram if you configured it).
4. Open the service drill-down and click an exemplar dot on the latency panel.
5. The trace opens in Tempo. The `recs.rank_candidates` span takes about 800 ms and has `chaos.injected=true`.
6. Click through to the logs of the same trace in Loki.
7. Run `make chaos-reset`.
8. The alert resolves. Resolving takes longer than detecting, because the 6h/30m window pair keeps the page firing for a while after the 5m/1h pair has cleared. This is expected; see the [latency runbook](docs/runbooks/storefront-latency-burn.md).

`make chaos-errors` does the same with 503s on `catalog` and fires `StorefrontAvailabilityBurn`.

## Screenshots

All of these come from the running lab with fictional Acme data.

<p align="center"><img src="docs/media/overview.png" alt="Platform overview dashboard during the fault: SLO tiles red, service map, latency spike with the chaos annotation." width="900"></p>

Platform overview during the fault. The orange line marks the injected chaos.

<p align="center"><img src="docs/media/slo-detail.png" alt="SLO detail dashboard with error budget burn-down and burn rates crossing the page thresholds." width="900"></p>

SLO detail for latency: the burn rates cross the page thresholds and the budget is spent.

<p align="center"><img src="docs/media/trace-waterfall.png" alt="Tempo trace waterfall with the recs.rank_candidates span at about 800 ms and chaos.injected set to true." width="900"></p>

The exemplar's trace. The slow span is `recs.rank_candidates`, with `chaos.injected=true`.

<p align="center"><img src="docs/media/beyla.png" alt="Beyla and eBPF dashboard for the catalog service: instrumented process, request rate, latency and Postgres spans." width="900"></p>

The `catalog` service has no tracing code. Beyla produces these spans from the kernel.

## Architecture

```mermaid
flowchart LR
  k6[k6 load] --> sf

  subgraph app[network: app]
    sf[storefront<br/>Elixir / Phoenix<br/>OTel SDK]
    rc[recs<br/>Python / FastAPI<br/>OTel SDK]
    ct[catalog<br/>Go<br/>no SDK]
    pg[(Postgres)]
    sf --> ct
    sf --> rc
    rc --> ct
    ct --> pg
  end

  by[Beyla eBPF] -. uprobes on catalog .-> ct

  subgraph obs[network: obs]
    oc[OTel Collector<br/>spanmetrics, servicegraph,<br/>tail_sampling]
    pr[Prometheus<br/>OTLP receiver, exemplars]
    tp[Tempo]
    lk[Loki]
    al[Alloy]
    am[Alertmanager]
    gf[Grafana]
    sk[alert-sink]
  end

  sf -- OTLP --> oc
  rc -- OTLP --> oc
  by -- OTLP --> oc
  oc -- traces --> tp
  oc -- RED + service graph metrics --> pr
  al -- container logs --> lk
  pr -- alerts --> am
  am --> sk
  am -. if secrets present .-> tg[Telegram]
  gf --> pr & tp & lk
```

More in [docs/architecture.md](docs/architecture.md).

## Edge security

With `PROFILE=edge`, every request goes through HAProxy. It terminates TLS on 8443 (self-signed; 8088 redirects), rate limits each source, mints the trace id, and asks Coraza (OWASP CRS 4.30.0) for a verdict. Suricata shares HAProxy's network namespace and watches the client leg and the plain-HTTP backend leg. Details: [docs/architecture.md](docs/architecture.md#edge-profile-edge).

```mermaid
flowchart LR
  a[client or attacker] -- "TLS 8443" --> hp[HAProxy<br/>trace id, rate limit]
  hp -- SPOP --> cz[Coraza + CRS<br/>block at PL1, detect at PL2]
  hp -- "HTTP, traceparent,<br/>X-Request-ID" --> sf[storefront]
  su[Suricata<br/>HAProxy namespace] -. both legs .-> hp
  hp & cz & su -- logs --> al[Alloy] --> lk[Loki, Prometheus]
  lk --> am[Alertmanager] --> tg[sink, Telegram]
```

Three click paths. Each ends with an alert in the sink (http://localhost:9095/alerts) and the request id you can follow.

1. **SQL injection.** `make attack SCENARIO=sqli` sends 20 payloads. Each gets a 403 with an `X-Request-ID`. `WafAttackBlocked` arrives with the attack family and a Logs link. Open `e2t-edge`, then Explore on the id: the HAProxy line and the Coraza audit line show CRS rule 942xxx. There is no trace for a blocked request, because it never reaches the app; the logs are the record.
2. **XSS.** `make attack SCENARIO=xss` does the same with script payloads, family `xss`. The clean request at the end of `make demo-edge` shows the other side: its `X-Request-ID` is the Tempo trace id, with `waf.anomaly_score` on the `storefront` span.
3. **Recon.** `make attack SCENARIO=recon` runs three `nmap -sT` sweeps of ports 1 to 1024 at the edge, 20 s apart. `IdsReconDetected` arrives with the signature, and the `IDS` row of `e2t-edge` shows the legs.

<p align="center"><img src="docs/media/edge-ids.png" alt="IDS row of the e2t-edge dashboard after a recon run: alerts by severity and leg, top signatures with the TCP port sweep, custom rule hits and capture counters." width="900"></p>

The fourth scenario is the one you tune with. `make attack SCENARIO=fp` raises blocking to paranoia level 2, lets k6 send gift notes, and a note like `Happy birthday -- love, Dad` is blocked (CRS rule 942440). `WafGoodTrafficBlocked` fires. The script then loads one exclusion (that rule, that field, that route), runs the go-ftw pair that proves the note passes and a real attack in the same field does not, and waits for the alert to resolve (about 10 minutes). [Runbook](docs/runbooks/waf-false-positive.md) and [ADR-0014](docs/adr/0014-crs-paranoia-and-exclusions.md).

<p align="center"><img src="docs/media/fp-walkthrough.png" alt="False positive walkthrough in four panels: the blocked gift note with rule 942440, the WafGoodTrafficBlocked page, the one exclusion applied, and the note passing while attacks in the same field are still blocked." width="900"></p>

Limits, stated plainly:

- **Blocked requests have no trace.** The official HAProxy image has no OpenTelemetry filter ([ADR-0013](docs/adr/0013-trace-id-minted-at-edge.md)).
- **Request bodies over 64 KiB are rejected, responses are not inspected** ([ADR-0011](docs/adr/0011-coraza-spoa-agent.md)).
- **The WAF fails open.** If the agent is down, requests pass and `WafAgentDown` pages within about 2 minutes ([ADR-0016](docs/adr/0016-waf-fails-open.md)).
- **SQL injection in the URL path is only detected at PL1, not blocked.** The scenarios put payloads in a query parameter.
- **Suricata sees TLS metadata on 8443, not HTTP.** HTTP is visible on 8088 and on the backend leg. Live capture is verified on Linux only; Docker Desktop on macOS is untested. Replay tests run anywhere.
- Tests: go-ftw runs our 25 attack and clean cases, the walkthrough suite, and the upstream CRS regression (5231 tests, none failing); pcap replay checks the Suricata rules.

## Telegram (optional)

Create `secrets/telegram_bot_token.txt` and `secrets/telegram_chat_id.txt`, then run `make up`. Messages look like this: a severity header, SLO, burn rate with remaining budget, start time with duration, and Dashboard, Traces and Runbook links.

<p align="center"><img src="docs/media/telegram.png" alt="Telegram forum topics: a PAGE and a TICKET for StorefrontLatencyBurn, each followed by its RESOLVED message, with SLO, burn rate over the alert window, remaining budget and Dashboard, Traces and Runbook links." width="900"></p>

Telegram forum topics are optional. If your chat is a group with Topics enabled, set the topic ids in `.env` (gitignored): `TELEGRAM_THREAD_PAGE`, `TELEGRAM_THREAD_TICKET` and `TELEGRAM_THREAD_HEARTBEAT`. Page alerts go to the first topic, ticket alerts to the second, and a silent one-line Watchdog heartbeat (every 12h) to the third. Unset or `0` sends everything to the main chat. `compose.telegram.yaml` writes the ids into the Alertmanager config at container start.

## Profiles

| Profile | Adds | Status | Docker memory |
|---|---|---|---|
| `lite` | Demo app, metrics, logs, traces, SLOs, chaos | v0.1, available | about 4 GiB |
| `edge` | HAProxy with TLS and rate limit, Coraza WAF, Suricata | v0.2, available | about 6 GiB |
| `full` | Wazuh SIEM | planned, v0.3 | about 14 to 16 GiB |
| `k8s` | kind and Cilium | planned, v0.4 | about 8 GiB |

## Sizing

Measured on a Linux 6.8 x86_64 VM, after about 45 minutes at 5 requests per second (`lite`), and on a 6 vCPU, 7.75 GiB Docker VM after about 28 minutes including the attack scenarios (`edge`). Method and per-service numbers: [docs/sizing.md](docs/sizing.md).

| | `lite` | `edge` |
|---|---|---|
| Memory in use, all containers | about 1.54 GiB | about 1.7 GiB (peak 2.0 GiB) |
| Sum of configured `mem_limit` | about 5.1 GiB | about 6.3 GiB |
| CPU | about 45% of one core | about 34% of one core (peak 75%) |
| Disk with default retention | under 5 GB | under 5 GB, plus an unrotated Suricata log (about 1 GB per day) |
| Docker memory to allow | 4 GiB | 6 GiB |
| macOS Docker Desktop | pending, not yet measured | pending, not yet measured |

Why three lite limits were raised: [docs/sizing.md](docs/sizing.md).

## Security notes

- Every published port binds to `127.0.0.1`. Nothing is exposed to the network.
- No default credentials. `make up` generates the Postgres, Grafana and chaos secrets into `.env` (mode 600, gitignored).
- Third-party images are pinned by digest ([ADR-0009](docs/adr/0009-supply-chain-pinning.md)).
- Most containers drop all capabilities, run with `no-new-privileges` and a read-only root filesystem. Several run as non-root users.
- Exception: Beyla needs eBPF capabilities, including SYS_ADMIN. It is not privileged, but it is the one powerful container.
- Suricata (edge profile) is the second container with extra capabilities: `NET_ADMIN`, `NET_RAW`, `SYS_NICE` and `DAC_OVERRIDE`. It is not privileged either.
- The attack scenarios send payloads only to the lab's own edge.
- Alloy reads the Docker API through a read-only socket proxy instead of mounting the socket ([ADR-0010](docs/adr/0010-docker-socket-proxy.md)).

Details and how to report a problem: [SECURITY.md](SECURITY.md).

## Repo map

| Path | Contents |
|---|---|
| `compose.yaml` | The lite profile |
| `compose.edge.yaml` | The edge profile overlay |
| `edge/` | HAProxy config, `coraza-spoa` build with CRS, Suricata build and rules, `attacker` image |
| `apps/` | `storefront` (Elixir), `recs` (Python), `catalog` (Go), `alert-sink` (Go) |
| `db/` | Postgres image and init SQL |
| `loadgen/k6/` | Traffic script |
| `otel-collector/`, `beyla/`, `alloy/` | Telemetry pipeline config |
| `prometheus/`, `alertmanager/`, `loki/`, `tempo/` | Backend config and rules |
| `slo/` | SLO spec; generated rules go to `prometheus/rules/slo/` |
| `grafana/` | Provisioning and dashboards |
| `tests/` | Rule unit tests and Alertmanager routing tests. `tests/waf/` go-ftw suites, `tests/ids/` pcaps and replay |
| `scripts/` | bootstrap, doctor, chaos, smoke |
| `docs/` | [Specs](docs/specs/), [Architecture](docs/architecture.md), [ADRs](docs/adr/), [runbooks](docs/runbooks/), [SLOs](docs/slo.md), [sizing](docs/sizing.md), [troubleshooting](docs/troubleshooting.md) |

## Roadmap

- v0.2, Edge: done. HAProxy, Coraza with OWASP CRS, Suricata, `make attack`, an edge SLO. See [Edge security](#edge-security).
- v0.3, SIEM: Wazuh single node with agents and custom correlation rules, forwarding alerts through the same Alertmanager.
- v0.4, Kubernetes: kind with Cilium (Hubble, default-deny network policies), Kustomize and Helm, same scenarios.
- v0.5, Ask: plain-language questions over metrics, logs and traces, answered through read-only tool calls, with every claim linked to the query and time window it came from.

v0.3 and later do not exist yet.

## License

MIT. See [LICENSE](LICENSE).
