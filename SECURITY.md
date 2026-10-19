# Security

edge-to-trace is a local lab. It is not meant to be exposed to a network or to run production traffic.

## Reporting a problem

Open a private security advisory on the GitHub repository, or email the maintainer through the address on the GitHub profile. Please do not file public issues for security problems. This is a one-person project; expect a reply in a few days, not hours.

## Defaults

- All published ports bind to `127.0.0.1`: 8080, 3000, 9090, 9093, 9095, and with the edge profile 8443 and 8088 (8080 is then not published).
- No default credentials. `scripts/bootstrap.sh` generates the Postgres password, the Grafana admin password and the chaos admin token into `.env` and sets its mode to 600. It refuses to continue if `.env` is world-accessible. `.env` and `secrets/` are gitignored.
- `make demo` also sets `GRAFANA_VIEWERS_CAN_EDIT=true` so the anonymous viewer can open Explore (exemplar and trace links need it). That setting is off for plain `make up`. A public, read-only Grafana (planned for v0.4, see the roadmap) must keep it off and use a dedicated read-only role or a proxy that blocks Explore.
- Grafana allows an anonymous Viewer when `GRAFANA_ANONYMOUS_VIEWER=true` (the default). Set it to `false` if other users share your machine or you change the port binding.
- Third-party images are pinned as `tag@sha256`. Our own images are built locally.
- Containers use `no-new-privileges`. Most also drop all capabilities and use a read-only root filesystem. Postgres, Alloy and postgres-exporter run as non-root users.
- gitleaks runs in `make lint`.

## Known exceptions

- **Beyla** (eBPF) is the one powerful container. It runs without `privileged` but with these capabilities: BPF, PERFMON, SYS_PTRACE, NET_RAW, DAC_READ_SEARCH, CHECKPOINT_RESTORE and SYS_ADMIN. It also shares the PID namespace of `catalog`. SYS_ADMIN and SYS_PTRACE together are close to root on the host kernel. If Beyla cannot start on your host, `BEYLA_PRIVILEGED=1` selects a privileged override, which is broader still. Only use it on a machine you control.
- **docker-socket-proxy** mounts `/var/run/docker.sock` read-only and exposes only the containers and networks API groups. Read access still shows container environment variables. It does not use the read-only root and capability drop that the other containers use.
- The **chaos admin API** (port 9000 on the demo services) is not published to the host and needs the `X-Chaos-Token` header. The token is in `.env`.
- **Telegram** (optional): the bot token and chat ID are read from `secrets/telegram_bot_token.txt` and `secrets/telegram_chat_id.txt`. Do not put them in `.env`.
- The lab has no TLS between containers and no authentication on internal ports. That is by design for a single-host lab.

## Edge profile

- The attack scenarios (`make attack`, `make demo-edge`) send attack payloads only to the lab's own edge, from the `attacker` container on the `edge` network. Nothing leaves the host. Do not point them at anything else, and do not run them on a network where a scan would be unwelcome. The `recon` scenario runs `nmap` against the HAProxy container only.
- The TLS certificate is self-signed, generated on first start into `secrets/edge/` (gitignored, mode 600). It protects nothing beyond the lab.
- The WAF fails open: if `coraza-spoa` is down, requests pass unfiltered and `WafAgentDown` pages ([ADR-0016](docs/adr/0016-waf-fails-open.md)).
- Request bodies over 64 KiB on `/api/*` are rejected, and responses are not inspected ([ADR-0011](docs/adr/0011-coraza-spoa-agent.md)).
- Audit logs redact `Cookie`, `Set-Cookie` and `Authorization` values, and bodies are not logged. `gift_note` is logged by length only.
- **Suricata** is the second container with extra capabilities: `NET_ADMIN`, `NET_RAW`, `SYS_NICE` and `DAC_OVERRIDE`. It is not privileged, has a read-only root filesystem, and shares the network namespace of HAProxy. That gives it a view of the edge, app and waf traffic of the lab, which is the point of an IDS.
- The ET Open rules are downloaded when the image is built, so the build needs internet access.
- The `User-Agent: e2t-k6/1.0` that marks known-good traffic can be spoofed. It only feeds an alert, never a decision.

## Scope

Reports about the lab's own configuration are welcome. Issues in upstream projects (Grafana, Prometheus, and so on) should go to those projects.
