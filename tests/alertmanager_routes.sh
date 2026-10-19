#!/usr/bin/env bash
# Routing and inhibition checks for alertmanager/alertmanager.yml (run through the Alertmanager image, no local install).
set -euo pipefail
cd "$(dirname "$0")/.."
AM_IMAGE=$(grep -o 'prom/alertmanager:[^ ]*' compose.yaml | head -1)
amtool() { ${DOCKER:-docker} run --rm --entrypoint amtool -v "$PWD/alertmanager:/c:ro" -v "$PWD/tests/alertmanager:/t:ro" "$AM_IMAGE" "$@"; }
amtool check-config /c/alertmanager.yml >/dev/null
r() { amtool config routes test --config.file=/c/alertmanager.yml "$@" | tr -d '\r'; }
[ "$(r severity=page alertname=StorefrontLatencyBurn)" = page ]
[ "$(r severity=ticket alertname=TargetDown)" = ticket ]
[ "$(r alertname=Watchdog severity=none)" = sink ]
[ "$(r severity=page alertname=SmokeSynthetic synthetic=true)" = sink ]
# v0.2 WAF alerts reuse the page and ticket routes
[ "$(r severity=page alertname=WafAgentDown)" = page ]
[ "$(r severity=page alertname=WafBlockSpike)" = page ]
[ "$(r severity=page alertname=WafGoodTrafficBlocked)" = page ]
[ "$(r severity=ticket alertname=WafAttackBlocked family=sqli)" = ticket ]
# v0.2 IDS alerts
[ "$(r severity=page alertname=IdsWafBypassSuspected)" = page ]
[ "$(r severity=ticket alertname=IdsHighSeverityAlert category=x)" = ticket ]
[ "$(r severity=ticket alertname=IdsReconDetected)" = ticket ]
[ "$(r severity=ticket alertname=SuricataUnhealthy)" = ticket ]
# every edge alert has a route; the SLO burn pair comes from sloth with sloth labels
[ "$(r severity=page alertname=EdgeAvailabilityBurn sloth_service=edge sloth_slo=availability)" = page ]
[ "$(r severity=ticket alertname=EdgeAvailabilityBurn sloth_service=edge sloth_slo=availability)" = ticket ]
[ "$(r severity=ticket alertname=WafAttackBlocked family=xss)" = ticket ]
[ "$(r severity=ticket alertname=IdsReconDetected signature=recon)" = ticket ]
# the Telegram variant keeps the same tree: synthetic alerts stay in the sink, real pages go to Telegram
rt() { amtool config routes test --config.file=/c/alertmanager.telegram.yml "$@" | tr -d '\r'; }
[ "$(rt severity=page alertname=SmokeSynthetic synthetic=true)" = sink ]
[ "$(rt severity=page alertname=StorefrontLatencyBurn)" = page ]
[ "$(rt severity=page alertname=WafAgentDown)" = page ]
[ "$(rt severity=page alertname=IdsWafBypassSuspected)" = page ]
[ "$(rt severity=page alertname=EdgeAvailabilityBurn sloth_service=edge sloth_slo=availability)" = page ]
[ "$(rt severity=page alertname=WafBlockSpike)" = page ]
[ "$(rt severity=page alertname=WafGoodTrafficBlocked)" = page ]
[ "$(rt severity=ticket alertname=WafAttackBlocked family=sqli)" = ticket ]
[ "$(rt severity=ticket alertname=IdsHighSeverityAlert category=x signature=x)" = ticket ]
[ "$(rt severity=ticket alertname=IdsReconDetected signature=recon)" = ticket ]
[ "$(rt severity=ticket alertname=SuricataUnhealthy)" = ticket ]
[ "$(rt alertname=Watchdog severity=none)" = "sink,heartbeat" ]
# the security variant of the Telegram template: chosen by the family or signature label, with Logs, Dashboard and Runbook links
out=$(amtool template render --template.glob='/c/templates/*.tmpl' --template.text='{{ template "e2t.telegram" . }}' --template.data=/t/render.json | tr -d '\r')
echo "$out" | grep -q 'Family</code> sqli'
echo "$out" | grep -q 'Count </code> 5 in 5m'
echo "$out" | grep -q 'Rule  </code> WAF bypass markers'
[ "$(echo "$out" | grep -c '>Logs</a>')" = 2 ]
[ "$(echo "$out" | grep -c '>Dashboard</a>')" = 3 ]
[ "$(echo "$out" | grep -c '>Runbook</a>')" = 3 ]
# an alert with neither label keeps the generic layout
[ "$(echo "$out" | grep -c 'What  </code>')" = 3 ]
! echo "$out" | grep -q 'Family</code> WafAgent'
echo "alertmanager template: ok"
echo "alertmanager routes: ok"
