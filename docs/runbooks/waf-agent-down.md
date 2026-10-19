# WafAgentDown

Severity: page. HAProxy cannot get a verdict from `coraza-spoa`: its health check fails, or SPOE calls time out.

## What it means

The WAF fails open (decision D3, ADR-0016): HAProxy keeps serving and logs `"waf_action":"down"` instead of returning 503. So users are fine and the edge SLO is not burned, but **every request is going through unfiltered**. That is the reason this pages.

### Overload also fails open

The agent does not have to be dead. If the host is overloaded (a load average far above the CPU count), a verdict can take longer than the SPOE processing timeout (1 s, `edge/haproxy/coraza.cfg`). HAProxy then passes that request uninspected and logs `"waf_action":"down"` for it, while the agent and its health check stay fine. On a dev host with load above 30, about 6 of 20 sqli payloads came back 200 at the old 500 ms timeout. This is by design (fail open), so under overload some attacks are not blocked.

How to see it:
- `sum(increase(e2t_waf_requests_total{action="down"}[5m]))` is the count of fail-open requests. Divide by `sum(increase(e2t_waf_requests_total[5m]))` for the share.
- `WafAgentDown` fires only when the agent backend is down or more than half of the requests in 2 minutes failed open. A partial overload (say 30 percent) shows in the metric and the `waf_action="down"` log lines, not as a page.
- Fix the load (or give the host more CPU), not the timeout. Raising the timeout further only makes every slow request wait longer before it passes.

## First 5 minutes

1. Is the agent running? `docker compose --profile lite --profile edge ps coraza-spoa`, then `make logs S=coraza-spoa`.
2. What does HAProxy think? `haproxy_backend_status{proxy="coraza-spoa",state="UP"}` in Prometheus, and the log lines: `{service_name="haproxy"} | json | waf_action="down"`.
3. Out of memory? The agent has a 256 MiB limit; PL2 rules plus large bodies can reach it. `docker inspect -f '{{.State.OOMKilled}}' <container>`.

## Mitigation

- Restart it: `docker compose --profile lite --profile edge up -d coraza-spoa`. HAProxy picks it up on the next health check, within a few seconds.
- If the cause is a bad rule or exclusion you just added, revert the last edit in `edge/coraza-spoa/` and rebuild.
- If the agent cannot come back soon, say so in the incident channel: the site is running without a WAF.

## Follow-up

- The alert resolves about a minute after `haproxy_backend_status{proxy="coraza-spoa",state="UP"}` returns to 1.
- 5xx that happened while the agent was down are excluded from the edge availability SLO. Check that no 5xx are hiding behind that exclusion: `sum(rate(haproxy_frontend_http_responses_total{proxy="edge",code="5xx"}[5m]))`.
