# IdsWafBypassSuspected

Severity: page. Suricata saw attack markers in a request on the backend leg (sid 9000005) or SQL error text in an answer from the storefront (sid 9000006).

## What it means

The backend leg is plain HTTP between HAProxy and the storefront, after the WAF ran. Neither sid should ever fire while Coraza works: 9000005 means a request with SQL or script markers got past the WAF (or the WAF was down or bypassed), 9000006 means the app answered with a database error, which usually means a malformed query reached Postgres. It pages because it is the one case where the first line of defense and the second disagree.

## First 5 minutes

1. Find the alert: `{service_name="suricata", event_type="alert"} | signature_id=~"9000005|9000006"`. Note `trace_id` (from the `traceparent` header), `src_ip` and the URL.
2. What did the WAF say about that request? `{service_name="haproxy"} |= "<trace_id>"` shows `waf_action`, `waf_score` and `waf_rules`. Then `{service_name="coraza-spoa"} |= "<trace_id>"` for the audit line.
   - `waf_action="down"`: the agent was unavailable. See [waf-agent-down.md](waf-agent-down.md); the request went through unfiltered by design (ADR-0016).
   - `waf_action="scored"` with rule ids: a paranoia level 2 hit. At level 1 it passes by design. Decide whether the payload is dangerous, then see [waf-attack-blocked.md](waf-attack-blocked.md).
   - `waf_action="passed"` with no rule ids: a real bypass. The payload is a gap in CRS or in our exclusions.
3. What did the app do? Open the trace in Tempo (`trace_id`) and check the status and any error span. A 5xx or a database error means the payload had an effect.

## Mitigation

- Real bypass: write the payload as a go-ftw test in `tests/waf/suites/` first (it must fail), then close the gap: a tighter exclusion, a custom rule in `edge/coraza-spoa/`, or a higher paranoia level for that route. Rebuild with `make up PROFILE=edge`.
- If the app is leaking error text (9000006), fix the handler so it returns a generic error, and check the logs for earlier requests from the same `src_ip`.
- False positive of 9000005 or 9000006 (a legitimate request that looks like SQL, an app message that contains the word "syntax error"): narrow the rule in `edge/suricata/rules/e2t.rules` and add the traffic to the clean pcap with `tests/ids/make-pcaps.sh`.

## Follow-up

- The alert resolves five minutes after the last matching alert. Keep the incident open until the go-ftw test for the payload passes in CI.
