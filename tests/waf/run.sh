#!/usr/bin/env bash
# Boots the WAF test stack (production edge config + real coraza-spoa + echo backend) and runs go-ftw.
#   tests/waf/run.sh            our suites (tests/waf/suites), blocking at PL1
#   tests/waf/run.sh fp         the false positive walkthrough suite (tests/waf/suites-fp): blocking at PL2 plus the prepared exclusion
#   tests/waf/run.sh crs <dir>  upstream CRS regression tests from <dir>, blocking at PL2 (cloud mode, status only)
# Run it on the Docker host: compose bind-mounts files from this checkout.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/usr/local/bin"
mode=${1:-ours}
C="docker compose"

mkdir -p certs
if [ ! -f certs/shop.pem ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=shop.acme.test" -keyout certs/k.pem -out certs/c.pem >/dev/null 2>&1
  cat certs/c.pem certs/k.pem > certs/shop.pem
  rm certs/k.pem certs/c.pem
  chmod 644 certs/shop.pem
fi

mkdir -p .runtime-none
if [ "$mode" = fp ]; then
  rm -rf .runtime-fp && mkdir .runtime-fp
  cp ../../edge/coraza-spoa/prepared/blocking-pl2.conf .runtime-fp/blocking-pl.conf
  cp ../../edge/coraza-spoa/prepared/gift-note-942440.conf .runtime-fp/exclusions.conf
  export WAF_RUNTIME=./.runtime-fp
  dir=/suites-fp
  cfg=/.ftw.yaml
  excl='^$'
elif [ "$mode" = crs ]; then
  export WAF_CRS_SETUP=./crs-setup-pl2.conf
  export CRS_TESTS=${2:?usage: run.sh crs <dir with CRS regression tests>}
  dir=/crs-tests
  # Upstream tests request arbitrary paths, so run them against a copy of the edge config without the /api allowlist.
  mkdir -p .cfg-crs
  cp ../../edge/haproxy/coraza.cfg .cfg-crs/
  grep -v 'return status 404' ../../edge/haproxy/haproxy.cfg > .cfg-crs/haproxy.cfg
  export EDGE_CFG_DIR=./.cfg-crs
  cfg=/ftw-crs.yaml
  # go-ftw 2.6.1 refuses to send a raw CR or LF in a header value and aborts the whole run on these tests.
  excl='^(921140|942480)-'
else
  dir=/suites
  cfg=/.ftw.yaml
  excl='^$'
fi

cleanup() { $C --profile ftw down -v --remove-orphans >/dev/null 2>&1 || true; }
trap cleanup EXIT
$C --profile ftw up -d --build --wait haproxy >/dev/null
$C --profile ftw run --rm ftw --config "$cfg" run -d "$dir" --skip-tls-verification --show-failures-only --read-timeout 20s --exclude "$excl"
