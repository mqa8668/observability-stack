# ADR-0014: CRS blocks at paranoia level 1, detects at level 2, and exclusions are narrow

Status: Accepted

## Context

CRS at higher paranoia levels catches more and blocks real users more. The lab should show both sides, and show how a false positive is fixed.

## Decision

- CRS 4.30.0, pinned by archive sha256 in `edge/coraza-spoa/Dockerfile` and checked by `scripts/check-pins.sh`.
- `blocking_paranoia_level=1`, `detection_paranoia_level=2`. PL1 rules block at an inbound anomaly score of 5 (the CRS default). PL2 rules run and score but do not block, and their hits feed the "would block at PL2" panel.
- The blocking level and exclusions are files, because Coraza cannot read the environment. `Include /etc/crs/runtime/*.conf` ends the baked exclusion file, and `edge/coraza-spoa/runtime/` is bind-mounted read-only. The false positive walkthrough puts `blocking-pl2.conf` and later `gift-note-942440.conf` there and restarts only the agent.
- An exclusion is the narrowest that works: one rule, one parameter, one route. It uses `ctl:ruleRemoveTargetById` scoped by `REQUEST_FILENAME` and method, never a rule removal. Every exclusion has a comment block (date, rule, route, parameter, reason) and a go-ftw pair: the legitimate request passes, and an attack in the same parameter is still blocked by another rule.
- The JSON body processor is set for `application/json`.

## Consequences

- Findings from the lab. SQL injection in the URL path is only detected at PL1, not blocked: the matches (942101 and 932240) are PL2 rules. Payloads in a query parameter or a body are blocked. The scenarios therefore use a query parameter.
- `Happy birthday -- love, Dad` in `gift_note` trips only PL2 rule 942440. It passes at PL1 and is blocked once blocking moves to PL2. The exclusion removes 942440 for `ARGS:json.gift_note` on `POST /api/orders`, and the same text elsewhere is still blocked.
- A second `SecAction` with id 900000 is rejected by Coraza, so the PL override uses its own id (9100101).
- The attack family in metrics is a heuristic (XSS first, then SQLi, LFI, RCE). `paranoia_level` is 1 when the blocking score is above 0 and 2 otherwise.
- The upstream CRS regression suite runs at PL2 against a copy of the edge config without the `/api` allowlist: 5231 tests, 0 failed, 10 ignored with reasons in `tests/waf/ftw-crs.yaml`.

## Alternatives considered

- Block at PL2 from the start: fewer attacks pass and more demo traffic is blocked, and there is no tuning story.
- Disable a rule globally to fix a false positive: simpler and hides real attacks.
- An environment variable for the level: not readable by Coraza.
