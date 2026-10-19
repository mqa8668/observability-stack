#!/usr/bin/env bash
# Replays every pcap in tests/ids/pcaps through the real e2t/suricata image and checks eve.json.
# Local sids (9000001 to 9000099) must fire exactly where expected. ET Open changes daily, so it is checked by
# signature prefix ("ET SCAN"), never by sid. No bind mounts: pcaps go in on stdin and eve.json comes back on stdout.
#   tests/ids/run.sh [image]     default image: e2t/suricata:dev (build it with `docker build -t e2t/suricata:dev edge/suricata`)
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/usr/local/bin"
IMG=${1:-e2t/suricata:dev}
if command -v jq >/dev/null; then JQ() { jq "$@"; }; else
  JQ() { docker run --rm -i --entrypoint jq nicolaka/netshoot@sha256:7f08c4aff13ff61a35d30e30c5c1ea8396eac6ab4ce19fd02d5a4b3b5d0d09a2 "$@"; }
fi

fail=0
# check PCAP "expected local sids, space separated, sorted" "ET signature prefix that must also fire, or empty"
check() {
  local name=$1 want=$2 et=${3:-}
  local eve got
  eve=$(docker run --rm -i --entrypoint sh "$IMG" -c 'mkdir -p /tmp/o && cat > /tmp/in.pcap && suricata -c /opt/e2t/suricata.yaml -r /tmp/in.pcap -l /tmp/o -k none >/dev/null 2>&1; cat /tmp/o/eve.json' < "pcaps/$name.pcap")
  got=$(JQ -r 'select(.event_type=="alert") | .alert.signature_id | select(. >= 9000000 and . < 9000100)' <<<"$eve" | sort -u | tr '\n' ' ' | sed 's/ $//')
  if [ "$got" = "$want" ]; then echo "ok   $name: local sids [$got]"; else echo "FAIL $name: local sids [$got], want [$want]"; fail=1; fi
  if [ -n "$et" ]; then
    n=$(JQ -r --arg p "$et" 'select(.event_type=="alert") | select(.alert.signature | startswith($p)) | .alert.signature_id' <<<"$eve" | wc -l | tr -d ' ')
    if [ "$n" -gt 0 ]; then echo "ok   $name: ET Open '$et' fired"; else echo "FAIL $name: no ET Open alert starting with '$et'"; fail=1; fi
  fi
}
check clean ""
check recon "9000001 9000002 9000003" "ET SCAN"
check tlsport "9000004"
check bypass "9000005 9000006"
[ "$fail" -eq 0 ] && echo "ids replay ok"
exit "$fail"
