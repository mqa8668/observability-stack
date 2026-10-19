# ADR-0013: The trace id minted at the edge is the request id

Status: Accepted. Spike S2 found no edge span source (see Consequences).

## Context

An alert about a blocked request needs a handle that opens the HAProxy line, the Coraza audit line and, when the request got through, the Tempo trace. A client-supplied id cannot be trusted.

## Decision

HAProxy mints a W3C trace context for every request.

- A client `traceparent` is dropped and replaced. The trace id is a UUID without dashes (32 hex characters), the span id 16 hex characters of another UUID.
- HAProxy sets `traceparent` and `X-Request-ID` (the same trace id) on the request to `storefront`, returns `X-Request-ID` on every response including 403, 413 and 429, and logs it as `trace_id`.
- The id is also the Coraza transaction id, so the audit log carries it. Suricata logs the `X-Request-ID` header on the backend leg.
- Alloy maps the id field of each source to `trace_id` structured metadata, so the Loki derived field to Tempo works for edge logs with no Grafana change.
- HAProxy removes any client `X-Waf-*` headers and sets its own. `storefront` copies `X-Request-ID` and the WAF headers into span attributes (`request.id`, `waf.anomaly_score`, `waf.rule_ids`) and the access log, through the plug `EdgeContext`. Values must match a strict shape or they are dropped.

## What the link looks like

| Event | Logs | Trace |
|---|---|---|
| Blocked by the WAF | HAProxy and Coraza lines with the same id | None. The request never reached the app |
| Scored at PL2, allowed | Same | Full waterfall with `waf.*` attributes |
| IDS alert on the backend leg | eve alert with the id | Full waterfall |
| IDS alert on the client leg (scan, TLS) | eve alert, matched by source address and port | None |

## Consequences

- No edge span. The official HAProxy 3.2 image is built without the OpenTelemetry filter, and Beyla attached to HAProxy emits a server span with its own random trace id and no parent. Tempo therefore shows `storefront` as the root, and for blocked requests there is no trace. Logs are the record. This is stated in the runbooks and the README.
- The id scheme does not depend on that outcome. If a later HAProxy ships the filter, the edge span can join the same trace.

## Alternatives considered

- Keep the client id: lets a client forge or collide ids.
- Beyla on HAProxy as the edge span: tested, does not join the minted trace.
- A separate request id next to the trace id: two ids to keep in step, no gain.
