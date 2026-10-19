# WafGoodTrafficBlocked

Severity: page. Known-good traffic, tagged by its User-Agent (the k6 load generator sends `e2t-k6/...`), was blocked by the WAF in the last 10 minutes.

## What it means

Either a rule matched a legitimate request, which is a false positive, or someone copied the k6 User-Agent into an attack. The second case is unlikely, but check the payload before you tune anything.

## First 5 minutes

1. Find the blocked known-good lines: `{service_name="haproxy"} | json | waf_action="blocked" | known_good="1"`. Note `trace_id`, `path` and `waf_rules`.
2. Open the Coraza audit line for that `trace_id`: `{service_name="coraza-spoa"} |= "<trace_id>"`. It names the rule id and the argument that matched (for example `ARGS:gift_note`).
3. Decide: is the request legitimate? If it is an attack, stop here.

## Fix it with the narrowest exclusion

Follow the tuning method in the spec (section 3.2):

1. Reproduce the request with a go-ftw test that must pass.
2. Add one exclusion to `edge/coraza-spoa/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf`: one rule, one parameter, one route. Prefer `ctl:ruleRemoveTargetById` scoped by `REQUEST_FILENAME` and method over removing a rule.
3. Add a second go-ftw test in the same parameter with a real attack, which must still be blocked by another rule.
4. Rebuild and restart the agent: `docker compose --profile lite --profile edge up -d --build coraza-spoa`.

To rehearse the whole sequence, run `make attack SCENARIO=fp`. It raises blocking to PL2, lets k6 send gift notes, waits for this page, and then applies the prepared exclusion (`edge/coraza-spoa/prepared/gift-note-942440.conf`) through the git-ignored `edge/coraza-spoa/runtime/` directory, which the agent reads at start. `make attack-reset` removes it again. In production the exclusion belongs in `REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf` and goes through the rebuild above.

## Mitigation while you work on it

Detection only: change `SecRuleEngine On` to `DetectionOnly` in `edge/coraza-spoa/coraza-spoa.yaml`, rebuild the agent, and treat every attack as unfiltered until it is back on. Only do this for a short time.

## Follow-up

- Check that the alert resolves after 10 minutes without a known-good block.
- Add the date and test ids to the comment block above the exclusion.
