# ADR-0015: Security metrics are derived in Alloy, not exported by separate exporters

Status: Accepted

## Context

The WAF and the IDS write JSON logs. Alerts and dashboards need counters. Options: a dedicated exporter per component, or counters derived from the logs in the agent that already ships them.

## Decision

Alloy `stage.metrics` turns HAProxy, Coraza and Suricata log lines into counters, and Prometheus scrapes Alloy as before. The families are `e2t_waf_requests_total`, `e2t_waf_rule_hits_total`, `e2t_waf_known_good_blocked_total`, `e2t_ids_alerts_total`, `e2t_ids_custom_alerts_total`, `e2t_suricata_stats_events_total`, `e2t_suricata_capture_packets_total` and `e2t_suricata_kernel_drops_total`.

- Labels are bounded: action, family (about ten values), paranoia level, severity, category, leg, signature class. Rule ids, signatures and source addresses never become labels. They stay in Loki.
- Alloy prefixes the names with `loki_process_custom_`. `prometheus.yml` strips the prefix and the component labels on the `alloy` job.
- HAProxy request counters still come from the HAProxy exporter on 8405.

## Consequences

- No exporter container for Suricata or the agent, which saves memory (Alloy went from 192m to 256m).
- Counters reset when Alloy restarts, and a counter is created by its first event, so `increase()` has no sample before it. Alerts use windows long enough for the restart case. The created-by-first-event case is a real limit: a single burst of IDS alerts leaves one sample and never fires `IdsReconDetected`. The recon scenario therefore runs three rounds.
- Alloy tails from the end of the eve file, so a restart does not count old alerts twice.
- A top source cannot be an alert label, so the Telegram message carries family or signature and a count, and the source is one click away in Loki.

## Alternatives considered

- A Suricata exporter and a Coraza exporter: more containers and more scrape jobs for the same data.
- Loki ruler alerts on LogQL: possible, but the SLO and rule tests already run on Prometheus, and promtool can unit test them.
