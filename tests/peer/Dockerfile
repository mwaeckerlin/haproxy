# The peers of the test: a backend that reads the PROXY protocol v2 header, a
# client, and a scan of the ports a container accepts.
FROM python
COPY proxy-peer.py proxy-client.py open-ports.py /usr/local/bin/
USER 65534:65534
