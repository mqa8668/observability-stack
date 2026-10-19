# WafAttackBlocked and WafBlockSpike

Severity: ticket (`WafAttackBlocked`, any block in 5 minutes) or page (`WafBlockSpike`, more than 2 blocks per second for 5 minutes).

## What it means

The WAF (Coraza with OWASP CRS, blocking at paranoia level 1) returned 403 to one or more requests. The alert carries the attack `family` (sqli, xss, lfi, rce, scanner, protocol and a few more). A single block is usually a scanner or a bot. A sustained spike is a real campaign, or a client that is broken and retrying.

## First 5 minutes

1. Open the HAProxy lines for blocked requests in Loki: `{service_name="haproxy"} | json | waf_action="blocked"`. Each line has `trace_id`, `client`, `path`, `waf_rules` and `waf_score`.
2. Group by source to see whether it is one address: `sum by (client) (count_over_time({service_name="haproxy"} | json | waf_action="blocked" [10m]))`.
3. Read the matching Coraza audit line with the same `trace_id`: `{service_name="coraza-spoa"} |= "<trace_id>"`. It lists the rule ids, messages and the matched data.
4. Check that real users are not affected: `WafGoodTrafficBlocked` firing at the same time means a false positive, so switch to [waf-false-positive.md](waf-false-positive.md).

## Tracing a blocked request

A blocked request never reaches the app, so Tempo has no spans for it. The logs are the record (decision D8). Requests that were scored but allowed do have a full trace, with `waf.anomaly_score` and `waf.rule_ids` on the storefront span.

## Mitigation

- One noisy source: nothing to do for the app, the WAF is doing its job. If the source should be cut off earlier, add a deny rule in `edge/haproxy/haproxy.cfg` and reload.
- Spike from legitimate traffic: follow the false positive runbook instead of loosening the WAF.

## Follow-up

- If a payload got through (a `scored` line with a high family count and a 2xx status), note the rule ids and raise it as a tuning ticket.
