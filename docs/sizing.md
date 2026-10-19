# Sizing

What the lite and edge profiles cost. Numbers are measured, not estimated, unless marked pending. The first part is lite (v0.1), the edge profile follows.

## Measurement setup

- Linux 6.8 x86_64 VM, 12 vCPU.
- About 45 minutes of running, with k6 at 5 requests per second, plus one latency chaos run.
- `docker stats --no-stream`, memory in MiB.

## Memory and limits

| Service | Measured (MiB) | `mem_limit` |
|---|---|---|
| tempo | 333 (peak about 520 under chaos plus trace queries) | 768m |
| beyla | 305 | 512m |
| grafana | 237 idle, about 500 with several dashboards and Explore open, peak 1088 with the `e2t-edge` dashboard open in 3 browser views at 5 s refresh | 1536m |
| storefront | 154 | 256m |
| prometheus | 105 | 512m |
| loki | 104 | 384m |
| otel-collector | 94 | 256m |
| alloy | 70 | 192m |
| recs | 60 | 192m |
| postgres | 39 | 256m |
| docker-socket-proxy | 24 | 32m |
| alertmanager | 22 | 64m |
| k6 | 17 | 128m |
| postgres-exporter | 10 | 32m |
| catalog | 9 | 64m |
| alert-sink | 6 | 32m |
| **Total** | **about 1.54 GiB** | **5216 MiB (about 5.1 GiB)** |

The limit total is the sum of the `mem_limit` values in `compose.yaml`. The `toolbox` helper (32m, `tools` profile) runs only when a script calls it and is not counted.

CPU: about 45% of one core in total, across all containers.

Disk: under 5 GB with the default retention: Loki 72h, Tempo 48h, Prometheus 7 days or 2 GB, whichever comes first.

## Platforms

| Platform | Result |
|---|---|
| Linux 6.8 x86_64, 12 vCPU | Measured, table above |
| macOS Docker Desktop (Apple Silicon and Intel) | **Pending. Not yet measured.** |

Give Docker at least 4 GiB. `make doctor` and `scripts/bootstrap.sh` warn below that. The measured total is well under it, but Docker Desktop also needs room for its VM and for image builds.

## Limits raised after measurement

The first draft used smaller limits. Three were raised once real numbers were in:

- **beyla: 256m to 512m.** eBPF map memory is charged to the container's cgroup. With 256m, creating maps failed with ENOMEM on Linux 6.8 and Beyla did not instrument anything. Steady use is 305 MiB, and the limit has to cover map creation too.
- **grafana: 256m, 384m, 640m, then 1536m.** 384m was OOM-killed over and over during the recording sessions (about 300 MiB heap plus 195 MiB page cache with several dashboards and Explore open), so the limit became 640m. 640m was then OOM-killed too when the `e2t-edge` dashboard (28 panels, Loki and Tempo queries) was opened in headless Chrome. M7 measured it on the dev host: three views of the dashboard (30 minutes, 6 hours and 24 hours) at a 5 s refresh peaked at 894 MiB of anonymous memory and 940 MiB in total under a 1 GiB limit, and 1072 and 1088 MiB under a 1536m limit. The limit is now 1536m, about 40 percent above that peak. A single view stays well below it. Earlier: 237 MiB measured is over 90% of 256m, which leaves no margin for a busy dashboard.
- **tempo: 384m to 512m to 768m.** A 512m limit was OOM-killed (anon RSS about 520 MiB) during a chaos run while traces were being queried, so the limit is now 768m. 333 MiB measured after 45 minutes with every trace kept (baseline sampling is 100%) is 87% of 384m, with more data still arriving.

Prometheus has a high limit (512m) and low use (105 MiB). It is kept high because memory grows with series count and retained exemplars (100000 max). Lower it only if you shorten retention.

## Edge profile (v0.2)

### Measurement setup

- Intel x86_64 colima VM, Linux 6.8, 6 vCPU and 7.75 GiB for Docker. Other projects' containers ran on the same VM (about 2.2 GiB), so the numbers below cover only the 19 edge-to-trace containers.
- A fresh stack: `make up PROFILE=edge` with new volumes. k6 at 5 requests per second through HAProxy the whole time.
- Timeline: 10 minutes of baseline traffic, then `make attack` for `sqli`, `xss` and `recon` (about 2.5 minutes in total), then 14 minutes idle (traffic only). About 28 minutes in all, shorter than the 45 minutes of the lite run.
- `docker stats --no-stream` every 25 seconds for every container. "Steady" is the median of the samples in the idle part (841 s), and "peak" is the largest sample of the whole run. The first minutes after start are included in the peaks, but sampling began after `make up` returned, so the start itself was measured separately: `coraza-spoa` and `suricata` were restarted and sampled about every 2 seconds for a minute, peaks 41 MiB and 213 MiB (no start-up spike beyond steady use).
- CPU is the sum of the per-container percentages, where 100% is one core.

### Memory and limits

Changed or new in the edge profile:

| Service | Steady (MiB) | Peak (MiB) | `mem_limit` |
|---|---|---|---|
| suricata | 213 | 214 | 768m |
| coraza-spoa | 46 | 48 | 256m |
| haproxy | 23 | 23 | 192m |
| alloy | 76 | 76 | 256m (was 192m) |
| attacker (`tools` profile, short-lived) | not sampled | | 64m |

The other services were in line with the lite table above (steady, in MiB): beyla 298, grafana 224, storefront 167, tempo 165 (peak 490 while the traces of the attack runs were queried), loki 129, prometheus 114, otel-collector 91, recs 59, postgres 32.

| Total, 19 containers | Value |
|---|---|
| Memory in use, steady (median) | 1729 MiB (about 1.7 GiB) |
| Memory in use, peak | 2007 MiB (about 2.0 GiB) |
| Sum of configured `mem_limit` | 6496 MiB (about 6.3 GiB; was 5600 MiB before the grafana limit went up) |
| CPU, steady (median) | about 34% of one core |
| CPU, peak | about 75% of one core |

Notes:

- The edge components themselves (HAProxy, Coraza, Suricata, and the extra Alloy use) add about 0.3 GiB in use, less than the 0.6 to 0.8 GiB planned in the spec. The lite and edge totals are from different VMs and different run lengths, so the difference between 1.54 and 1.7 GiB is indicative, not exact.
- Suricata dominates. Its use is flat because the ET Open categories are filtered (about 17.9k rules at the first build) and the rules are baked into the image. The 768m limit is kept as planned: it is 3.6 times the use, and rule counts grow with every rebuild. If you want the memory back, 512m is safe for this rule set.
- Every `mem_limit` was left as it was, and nothing was OOM-killed in this run or in the restarts. The one limit raised during v0.2 was HAProxy, 128m to 192m, so that a 64 KiB body fits the buffer.
- CPU was low. The `recon` scenario (three `nmap` sweeps of 1024 ports) did not move the median.
- Disk after the run: Tempo 184 MB, Postgres 66 MB, Loki 20 MB, Prometheus 16 MB, Grafana 2 MB, and the Suricata `eve` volume 22 MB. `eve.json` is not rotated and grew about 0.8 MB per minute here, including the attack runs and a stats event every 15 seconds for each of the three interfaces. That is about 1 GB per day. `make clean` removes it.

### Platforms

| Platform | Result |
|---|---|
| Linux 6.8 x86_64 colima VM, 6 vCPU, 7.75 GiB | Measured, tables above |
| GitHub `ubuntu-24.04` and `ubuntu-24.04-arm` runners | **Pending. Not yet measured.** The check needs the workflows on the default branch |
| macOS Docker Desktop | **Pending. Not yet measured.** Live Suricata capture is untested there |

Give Docker at least 6 GiB for `PROFILE=edge`. `make doctor` and `scripts/bootstrap.sh` warn below that. In use the stack is under 2 GiB, but the limits add up to 6.3 GiB, Grafana alone can use about 1.1 GiB with the edge dashboard open (so use peaks near 2.6 GiB), and Docker needs room for its VM and for image builds. On a 7.75 GiB VM the edge stack fits next to about 2.2 GiB of other containers, but not next to 4.5 GiB.

## Profiles

| Profile | Status | Expected Docker memory |
|---|---|---|
| lite | v0.1, built | about 4 GiB |
| edge | v0.2, built | about 6 GiB (limits 6.3 GiB, use under 2.6 GiB with the edge dashboard open) |
| full | planned v0.3 | about 14 to 16 GiB |
| k8s | planned v0.4 | about 8 GiB |

Lite and edge are built and measured. The `full` and `k8s` figures are planning targets, not measurements.
