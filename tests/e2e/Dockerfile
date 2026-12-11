# The image under test with a configuration of tests/e2e or examples, as a
# deployment provides it with a Docker config on /etc/haproxy/haproxy.cfg.
ARG BASE=mwaeckerlin/haproxy
FROM ${BASE}
ARG CONFIG
COPY --chmod=0644 ${CONFIG} /etc/haproxy/haproxy.cfg
