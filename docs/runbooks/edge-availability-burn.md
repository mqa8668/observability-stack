# EdgeAvailabilityBurn

Severity: page (fast burn) or ticket (slow burn). SLO: 99.5% of responses from the edge frontend are not 5xx, over 30 days. WAF 403s and rate limit 429s count as good events, for the same reason 4xx do not burn the storefront budget (see [docs/slo.md](../slo.md)).

## What it means

HAProxy is answering with 5xx fast enough to use up the 30-day budget too soon. Burn windows are the same as in [StorefrontAvailabilityBurn](storefront-availability-burn.md).

## First 5 minutes

1. Ask which side is failing. Edge 5xx with a healthy storefront SLO means HAProxy itself or the link to the backend (502, 503, 504). Edge 5xx that match storefront 5xx mean the app is the cause, so follow the storefront runbook.
2. Look at the HAProxy access lines in Loki: `{service_name="haproxy"} | json | status >= 500`. Each line carries `trace_id`; if the request reached the app, the same id opens the trace in Tempo.
3. Check the backend state in Prometheus: `haproxy_backend_status{proxy="app",state="UP"}` and `sum by (code) (rate(haproxy_frontend_http_responses_total{proxy="edge"}[5m]))`.
4. `docker compose --profile lite --profile edge ps`, then `make logs S=haproxy`.

## Likely causes

- `storefront` restarting or unhealthy: the backend check fails and HAProxy answers 503.
- Fault injection left on (`make chaos-errors`): reset with `make chaos-reset`.
- A bad edit of `edge/haproxy/haproxy.cfg` after a reload.

## Mitigation

- Restart the failing service: `docker compose --profile lite --profile edge up -d storefront haproxy`.
- Roll back the last change to the HAProxy config and run `make up PROFILE=edge`.

## Follow-up

- Confirm the alert resolves in Alertmanager and the sink. Longer windows clear later than the short ones.
- If the cause was the WAF agent being down, that has its own alert and is not counted here.
