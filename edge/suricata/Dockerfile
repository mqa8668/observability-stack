# Suricata with a filtered ET Open snapshot baked in at build time. ET Open is not vendored (licensing, changes daily).
# Everything lives under /opt/e2t: the base image declares /etc/suricata and /var/lib/suricata as volumes, and
# build-time changes under a volume path are thrown away.
FROM jasonish/suricata:8.0.2@sha256:8265743d05e225ed0a83c9223ec25fb2eeb019098e1f3d0c5d53a1db4d4d3559

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

COPY suricata.yaml disable.conf /opt/e2t/
COPY rules/e2t.rules /opt/e2t/e2t.rules

# Fetch ET Open for this Suricata version, drop the categories listed in disable.conf, and record what was fetched.
RUN cp /etc/suricata/classification.config /etc/suricata/reference.config /etc/suricata/threshold.config /opt/e2t/ \
 && mkdir -p /opt/e2t/data /opt/e2t/rules \
 && suricata-update -D /opt/e2t/data -o /opt/e2t/rules --no-test --no-reload --disable-conf /opt/e2t/disable.conf \
 && { echo "fetched=$(date -u +%Y-%m-%d)"; echo "sha256=$(sha256sum /opt/e2t/rules/suricata.rules | cut -d' ' -f1)"; \
      echo "rules=$(grep -c '^alert' /opt/e2t/rules/suricata.rules)"; } > /opt/e2t/et-snapshot.txt \
 && suricata -T -c /opt/e2t/suricata.yaml >/dev/null

LABEL org.opencontainers.image.title="e2t-suricata" \
      org.opencontainers.image.description="Suricata 8 with filtered ET Open plus the e2t local rules. Snapshot date and checksum: /opt/e2t/et-snapshot.txt"

ENTRYPOINT ["suricata", "-c", "/opt/e2t/suricata.yaml", "--af-packet"]
