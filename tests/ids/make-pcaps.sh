#!/usr/bin/env bash
# Regenerates tests/ids/pcaps/*.pcap from a throwaway two-container lab. Rerun only when the rules change.
# The lab network is 192.0.2.0/24 (RFC 5737 documentation range), so the pcaps carry no real addresses and need no rewriting.
# Run it anywhere `docker` works (files move with docker cp, no bind mounts).
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/usr/local/bin"
IMG=nicolaka/netshoot@sha256:7f08c4aff13ff61a35d30e30c5c1ea8396eac6ab4ce19fd02d5a4b3b5d0d09a2
NET=e2t-ids-lab
SRV=192.0.2.10
CLI=192.0.2.20
mkdir -p pcaps
cleanup() { docker rm -f e2t-ids-srv e2t-ids-cli >/dev/null 2>&1 || true; docker network rm $NET >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup
docker network create --subnet 192.0.2.0/24 $NET >/dev/null
docker run -d --name e2t-ids-srv --network $NET --ip $SRV --entrypoint sleep $IMG infinity >/dev/null
docker cp lab-server.py e2t-ids-srv:/lab-server.py
docker exec -d e2t-ids-srv python3 /lab-server.py
docker run -d --name e2t-ids-cli --network $NET --ip $CLI --entrypoint sleep $IMG infinity >/dev/null
sleep 2

# capture NAME COMMAND...: sniff in the server's namespace while the client runs the command.
capture() {
  local name=$1; shift
  docker exec -d e2t-ids-srv sh -c "tcpdump -i eth0 -U -s 0 -w /tmp/$name.pcap 'host $CLI'"
  sleep 1
  docker exec e2t-ids-cli sh -c "$*" >/dev/null 2>&1 || true
  sleep 1
  docker exec e2t-ids-srv pkill tcpdump
  sleep 1
  docker cp "e2t-ids-srv:/tmp/$name.pcap" "pcaps/$name.pcap"
}

# Quiet: normal API calls on the backend leg and a redirect-style call on 8088. Must raise no local alert.
capture clean "for i in 1 2 3 4 5; do curl -s -A 'e2t-k6/1.0' http://$SRV:8080/api/products/\$i; curl -s -A 'e2t-k6/1.0' -H 'traceparent: 00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01' http://$SRV:8080/api/orders; done; curl -s -A 'Mozilla/5.0' http://$SRV:8088/"
# 9000001 port sweep, 9000002 scanner User-Agent on 8088, 9000003 sensitive file probes
capture recon "for p in \$(seq 20001 20030); do nc -z -w1 $SRV \$p; done; curl -s -A 'sqlmap/1.8' http://$SRV:8088/?id=1; curl -s http://$SRV:8088/.env; curl -s http://$SRV:8088/.git/config; curl -s http://$SRV:8088/wp-login.php"
# 9000004 plain HTTP on the TLS port
capture tlsport "curl -s -A 'Mozilla/5.0' http://$SRV:8443/"
# 9000005 attack markers on the backend leg, 9000006 SQL error text in the answer
capture bypass "curl -s -g -A 'Mozilla/5.0' \"http://$SRV:8080/api/search?q=1%27%20or%201=1\"; curl -s -A 'Mozilla/5.0' 'http://$SRV:8080/api/leak'"
ls -l pcaps | awk 'NR>1 {print $5, $9}'
