# ADR-0012: Suricata in the edge network namespace, pcap replay in CI

Status: Accepted. Spike S3 passed on the dev host (Suricata 8.0.2, 2026-10-18). The GitHub runner checks (amd64 and arm64) have not been run yet.

## Context

Compose has no SPAN port. Three ways to give an IDS traffic: share a network namespace and sniff with af-packet, run Suricata with `network_mode: host` and sniff the Docker bridges, or only replay recorded pcaps.

## Decision

- Live: `network_mode: service:haproxy`. Suricata sees every interface of the HAProxy container: `eth0`, `eth1` and `eth2` (app, edge and waf networks), with af-packet, `cluster_flow` and one thread per interface. It runs with `NET_ADMIN`, `NET_RAW`, `SYS_NICE` and `DAC_OVERRIDE`. It is not privileged.
- CI: `suricata -r <pcap>` on committed pcaps, asserting on `eve.json`. The replay needs no live capture, so rules are testable on any runner.

## Why

It is the closest compose gets to a tap on the edge host. The backend leg is plain HTTP after the WAF, so Suricata can say when an attack got past Coraza (sid 9000005 and 9000006). That is a defense in depth check worth showing.

## Honest limits

- The client leg on 8443 is TLS. Suricata sees SNI, JA4 and the handshake, not HTTP. TLS 1.3 also hides the certificate. HTTP is visible on 8088 and on the backend leg.
- Recreating `haproxy` alone leaves Suricata in the dead namespace. `make up` recreates Suricata after HAProxy.
- Traffic through a published port shows the Docker gateway as source address. Scenarios run from the `attacker` container on the `edge` network so sources are real.
- veth offloads make checksums look wrong, so checksum validation is off on purpose.
- `network_mode: host` was rejected: it needs wider privileges, behaves differently on Docker Desktop and colima, and sniffs every project on the host.
- The `waf` leg carries SPOE traffic that no rule looks at.

## Where it runs

| Environment | Live capture | pcap replay |
|---|---|---|
| Linux, Docker Engine | Yes | Yes |
| colima on the Intel dev host (Linux 6.8) | Yes, verified | Yes |
| GitHub `ubuntu-24.04` | Not verified yet | Yes, in `edge.yml` |
| GitHub `ubuntu-24.04-arm` | Not verified yet | Image is multi-arch |
| Docker Desktop on macOS | Not tested | Yes |

## Consequences

- Live capture depends on the kernel and runtime. The replay tests do not.
- The ET Open rules are fetched when the image is built, so the build needs internet access and the rule set differs by day. The snapshot date and sha256 are printed at start and shown on `e2t-edge`.
