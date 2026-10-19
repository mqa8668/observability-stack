# Coraza SPOE agent (coraza-spoa) with OWASP CRS, both pinned. Pure Go, so the same file builds for amd64 and arm64.
# Bump a pin: change the version, then the sha256 (curl -sL <url> | sha256sum). scripts/check-pins.sh checks that both are set.
FROM golang:1.25-alpine@sha256:1ae0735f00daffa3aaf1363a5184c0d2dc55c78e3db4ec70241cdac97bf84b59 AS build
ARG CORAZA_SPOA_VERSION=v0.9.0
ARG TARGETARCH
ENV CGO_ENABLED=0 GOBIN=/out
RUN GOARCH=${TARGETARCH:-$(go env GOARCH)} go install -trimpath github.com/corazawaf/coraza-spoa@${CORAZA_SPOA_VERSION}

FROM golang:1.25-alpine@sha256:1ae0735f00daffa3aaf1363a5184c0d2dc55c78e3db4ec70241cdac97bf84b59 AS crs
ARG CRS_VERSION=4.30.0
ARG CRS_SHA256=a4bb3688ef6205b64471a9ccbf0d7b024eb8edf39b97c6f6c0006e7a948f8550
ADD --checksum=sha256:${CRS_SHA256} https://github.com/coreruleset/coreruleset/archive/refs/tags/v${CRS_VERSION}.tar.gz /crs.tgz
# Request rules and their data files only: response inspection is out of scope (spec section 2.2).
RUN mkdir -p /out/rules /src \
 && tar -xzf /crs.tgz -C /src --strip-components=1 \
 && cp /src/rules/REQUEST-9*.conf /src/rules/*.data /out/rules/

FROM gcr.io/distroless/static-debian13:nonroot@sha256:e2e927ec666bae08560abb3c55d0659eceabb657f56b6782ab500a9fc7f555e3
COPY --from=build /out/coraza-spoa /coraza-spoa
COPY --from=crs /out/rules /etc/crs/rules
COPY crs-setup.conf REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf /etc/crs/
COPY coraza-spoa.yaml /config.yaml
USER 65532:65532
ENTRYPOINT ["/coraza-spoa", "--config", "/config.yaml"]
