# SuricataUnhealthy

Severity: ticket. No Suricata `stats` event reached Prometheus for 5 minutes, or the kernel dropped more than 1% of the packets Suricata should have read.

## What it means

Either the IDS stopped, Alloy cannot read the eve log, or Suricata is overloaded. The edge keeps serving (the IDS is passive), but nothing is being inspected, so the IDS alerts cannot fire. Treat it as a blind spot until it is fixed.

## First 5 minutes

1. Is it running and healthy? `docker compose --profile lite --profile edge ps suricata`, then `make logs S=suricata`. Look for `Engine started`.
2. Is it watching the right namespace? Suricata shares HAProxy's network namespace. If HAProxy was recreated on its own, Suricata keeps watching the old, dead one and sees only loopback. Check `docker exec <suricata container> ip -o link`: you should see three interfaces besides `lo`. If not, recreate it: `docker compose --profile lite --profile edge up -d --force-recreate --no-deps suricata` (`make up PROFILE=edge` does this).
3. Is the eve log growing? `docker exec <suricata container> ls -l /var/log/suricata/eve.json`. If it grows but the alert stays, check Alloy: `make logs S=alloy` and the `e2t_suricata_stats_events_total` series in Prometheus.
4. Drops (`e2t_suricata_kernel_drops_total` over `e2t_suricata_capture_packets_total`): look at host load. The IDS has a 768 MiB limit and one thread per interface; a load test or a full scan can saturate a small VM.

## Mitigation

- Stale namespace or crashed container: recreate Suricata as above.
- Out of memory: `docker inspect -f '{{.State.OOMKilled}}' <container>`. If true, the ET Open snapshot grew; disable another category in `edge/suricata/disable.conf` and rebuild.
- Persistent drops: lower the load, or give the Docker VM more CPUs.

## Follow-up

- The alert resolves when stats events flow again and the drop ratio is below 1% for five minutes.
