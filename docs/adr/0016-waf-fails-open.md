# ADR-0016: The WAF fails open, and says so loudly

Status: Accepted

## Context

HAProxy asks `coraza-spoa` for a verdict on every request (ADR-0011). When the agent is down, slow or returns an error, HAProxy has to choose: refuse traffic (fail closed) or let it through unfiltered (fail open).

This is a small reference platform whose demo has to stay reachable, but a WAF that quietly stops filtering is also a bad habit to teach.

## Decision

Fail open, with a page.

- If the SPOE call fails or times out (processing timeout 1 s, raised from 500 ms after a host with load above 30 failed open on about a third of requests), HAProxy forwards the request and logs `"waf_action":"down"` instead of the verdict.
- The agent has a health check in the `coraza-spoa` backend. `haproxy_backend_status{proxy="coraza-spoa",state="UP"} == 0` and the count of `down` lines both feed `WafAgentDown`, a page after one minute.
- The edge availability SLO ignores 5xx while the agent is down (`slo/edge.yml`). A dead agent does not return 5xx by itself, because nothing is refused, so the exclusion only keeps unrelated errors during that window from being double reported. The page owns that state.
- The runbook (`docs/runbooks/waf-agent-down.md`) says in its first paragraph that the edge is unfiltered.

## Consequences

- During an agent outage, attacks reach the storefront. Suricata still sees them on the wire, and the storefront keeps its own input validation.
- Users never see an error caused by the WAF. The availability of the demo wins over blocking, and detection (the page) replaces prevention for the duration.
- The exclusion in the SLO is a judgment call: it is evaluated at the current moment, so 5xx recorded earlier in a long window are counted once the agent is back.
- A WAF that is wedged (answers, but never returns a verdict) still fails open after the processing timeout, which adds up to that timeout of latency per request until the health check catches it.

## Alternatives considered

- Fail closed (503 when the agent fails): the safest default for production, and it would burn the edge SLO with every agent restart. For a demo that is on all the time, not worth it.
- Fail open with only a ticket: an unfiltered edge is a security event, so a ticket is too quiet.
- Two agents behind one backend: right for production, and out of proportion here (one more 256 MiB container).
