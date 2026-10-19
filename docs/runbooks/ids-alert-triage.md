# IdsHighSeverityAlert and IdsReconDetected

Severity: ticket. Suricata, watching the HAProxy network namespace, raised a severity 1 alert (`IdsHighSeverityAlert`) or saw reconnaissance (`IdsReconDetected`: local sids 9000001 to 9000004, or an ET Open scan class alert).

## What it means

Suricata sees two legs. The **client leg** is TLS on 8443 (metadata only: SNI, JA4, no HTTP) and plain HTTP on 8088. The **backend leg** is decrypted HTTP from HAProxy to the storefront on 8080, after the WAF. Most recon alerts are client-leg noise from scanners. Anything on the backend leg is more serious, because the WAF let it through: if sid 9000005 or 9000006 fired, go to [waf-bypass-suspected.md](waf-bypass-suspected.md).

## First 5 minutes

1. Read the alerts: `{service_name="suricata", event_type="alert"}` in Loki. Each line has `alert.signature`, `alert.category`, `src_ip`, `dest_port` and, on the backend leg, the request headers. `signature_id` and `src_ip` are also structured metadata, so `| signature_id="9000003"` works.
2. Decide the leg. `dest_port` 8080 (or `src_port` 8080 for a response) is the backend leg; 8088 and 8443 are the client leg.
3. Correlate with HAProxy by source and time: `{service_name="haproxy"} | json | client="<src_ip>"`. On the backend leg the `traceparent` header is the request id, so `{service_name=~"haproxy|coraza-spoa"} |= "<trace_id>"` shows the WAF verdict and Tempo shows the trace.
4. True or false positive? A scanner User-Agent (9000002), a probe for `/.env` (9000003) or a port sweep (9000001) is a true positive by definition. ET Open signatures can be noisy: read the signature, the payload and the response status.

## Mitigation

- Real scanner: nothing is exposed that the WAF and the `/api` allowlist do not already cover. If the source should be cut off earlier, tighten the rate limit or add a deny entry in `edge/haproxy/haproxy.cfg` and reload HAProxy, then recreate Suricata (`make up PROFILE=edge` does both).
- False positive from an ET Open rule: add a suppress or threshold entry (`suppress gen_id 1, sig_id <sid>, track by_src, ip <addr>`) to a new `edge/suricata/threshold.config`, with a pcap in `tests/ids/pcaps/` that shows it, and run `tests/ids/run.sh`. ET Open is checked by category, never by sid, so the suppress entry is the only sid-specific thing.
- False positive from a local rule: fix the rule in `edge/suricata/rules/e2t.rules`, regenerate the pcaps with `tests/ids/make-pcaps.sh` if the traffic changed, and rerun `tests/ids/run.sh`. The clean pcap must still produce no local alert.

## Limit of the recon alert

The alert counters are created by the first event of a kind, so `increase()` has no earlier sample for it. One burst of scan alerts that never repeats leaves a single sample and may not fire `IdsReconDetected`. A real scan repeats, and `make attack SCENARIO=recon` runs three rounds for this reason. If you see recon in `{service_name="suricata"}` but no alert, check this first (see ADR-0015).

## Follow-up

- The alert resolves on its own five minutes after the last matching alert.
- If the source keeps coming back, record it in the incident notes. The lab does not ban addresses automatically.
