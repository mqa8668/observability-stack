# Scenario client for `make attack`: curl and nmap with fixed payloads (no sqlmap, no fuzzing), so every run looks the same.
# It runs on the edge network, so each run gets its own source address. Never started by `make up`.
FROM alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
# Pinned to the versions in Alpine 3.22 at the time of writing; bump them together with the base image.
RUN apk add --no-cache curl=8.14.1-r4 nmap=7.97-r0 \
 && adduser -D -u 10001 attacker
COPY attack.sh /usr/local/bin/attack
USER 10001:10001
ENTRYPOINT ["attack"]
