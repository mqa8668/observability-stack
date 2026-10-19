#!/usr/bin/env bash
# Every third-party image must be pinned by digest. Locally built images (e2t/*) are exempt.
set -euo pipefail
cd "$(dirname "$0")/.."
bad=0
while IFS= read -r line; do
  img=$(sed -E 's/^[^:]*:[0-9]+:[[:space:]]*image:[[:space:]]*//' <<<"$line")
  case "$img" in e2t/*) continue ;; esac
  grep -q '@sha256:' <<<"$img" || { echo "unpinned image: $line"; bad=1; }
done < <(grep -Hn -E '^[[:space:]]*image:' compose*.yaml | grep -v -E 'image:[[:space:]]*e2t/')
while IFS= read -r line; do
  grep -q '@sha256:' <<<"$line" || { echo "unpinned FROM: $line"; bad=1; }
done < <(grep -Hn -E '^FROM ' apps/*/Dockerfile db/Dockerfile edge/coraza-spoa/Dockerfile edge/suricata/Dockerfile edge/attacker/Dockerfile | grep -v -E 'FROM (build|deps|compile|test|runtime)\b' | grep -v -E 'FROM [a-z]+ AS')
# The WAF agent build pins its Go module by tag and the OWASP CRS archive by tag and sha256 (checked again by ADD --checksum).
df=edge/coraza-spoa/Dockerfile
grep -qE '^ARG CORAZA_SPOA_VERSION=v[0-9]+\.[0-9]+\.[0-9]+$' "$df" || { echo "coraza-spoa version not pinned in $df"; bad=1; }
grep -qE '^ARG CRS_VERSION=4\.[0-9]+\.[0-9]+$' "$df" || { echo "CRS version not pinned in $df"; bad=1; }
grep -qE '^ARG CRS_SHA256=[0-9a-f]{64}$' "$df" || { echo "CRS sha256 not pinned in $df"; bad=1; }
grep -qE '^ADD --checksum=sha256:\$\{CRS_SHA256\}' "$df" || { echo "CRS download is not verified with --checksum in $df"; bad=1; }
grep -qE 'ver:.OWASP_CRS/'"$(sed -n 's/^ARG CRS_VERSION=//p' "$df")" edge/coraza-spoa/crs-setup.conf || { echo "crs-setup.conf version differs from the pinned CRS"; bad=1; }
# The IDS base image is pinned by digest above; the ET Open snapshot is fetched at build time and recorded in the image.
grep -qE '^FROM jasonish/suricata:8\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}$' edge/suricata/Dockerfile || { echo "suricata base image not pinned by version and digest"; bad=1; }
grep -rn -E ':latest\b' compose*.yaml apps/*/Dockerfile db/Dockerfile && { echo "latest tag found"; bad=1; }
[ "$bad" -eq 0 ] && echo "pins ok"
exit "$bad"
