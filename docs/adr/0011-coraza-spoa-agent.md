# ADR-0011: Coraza as an HAProxy SPOE agent

Status: Accepted. Spike S1 passed on the dev host (amd64, 2026-10-18). The arm64 boot has not been run yet (see [the spec](../specs/v0.2-edge-security.md), section 10.4).

## Context

The README promised HAProxy at the edge. Coraza can sit there in two ways: as an SPOE agent (`coraza-spoa`) that HAProxy calls for each request, or as a module in a second proxy (Caddy with `coraza-caddy`) placed between HAProxy and the app.

## Decision

Use `coraza-spoa` v0.9.0. HAProxy sends each request (method, path, headers, buffered body, client address and the minted request id) to the agent over SPOP. The agent runs OWASP CRS and returns an action and the matched rule ids as transaction variables. HAProxy decides: `deny 403` for a block, pass otherwise, and pass when the agent fails or times out (ADR-0016). HAProxy writes the verdict (`waf_action`, `waf_score`, `waf_rules`) into its own access log line.

## Why

- One proxy, one access log, one place for TLS, rate limits and blocking. The verdict, the rate-limit state and the backend timing sit in the same log line with the same id.
- No extra HTTP hop. The agent sees a copy of the request and the response never passes through it.
- The blocking decision stays in `haproxy.cfg`.
- It is a less common but real integration, which suits a reference platform.

## Consequences

- Body inspection covers only what HAProxy buffers. `tune.bufsize` is 70000 and a `Content-Length` over 65536 on `/api/*` gets 413 before the agent is asked.
- Responses are not inspected, so the CRS 95x data leakage rules are not loaded. Only the `REQUEST-9*.conf` files are copied into the image.
- The agent needs a writable `/tmp` (tmpfs) under a read-only root. HAProxy 3.2 has no `substr` converter; the spike used `bytes(offset,length)`.
- The agent returns the blocking score only. Hits at the detection level show up as `scored` with score 0 and their rule ids.
- A second process to watch. `WafAgentDown` covers it, and because the WAF fails open the alert pages.
- `coraza-spoa` is younger than `coraza-caddy`, and HAProxy 3.1 rewrote SPOE. Compatibility with 3.2.26 was proven by the spike and by the go-ftw runs, not assumed.

## Alternatives considered

- Caddy with `coraza-caddy` behind HAProxy: the more mature integration, with response inspection, but an extra hop, a custom `xcaddy` build and a second access log. It was the accepted fallback if the spike failed. It was not needed.
- Caddy alone as the edge: contradicts the roadmap and drops the SPOE integration.
- ModSecurity v3 with an HAProxy SPOA: libmodsecurity is in maintenance mode, while Coraza is the active OWASP project.
