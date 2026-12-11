# Features

Numbered register of every feature; a number is never reused. Every feature is covered by tests listed in [TESTS.md](TESTS.md); the guard `tests/docs-contract.sh` fails when a feature has no test.

- **F1 — Client address for the services behind it.** HAProxy forwards every connection of a frontend as TCP to its backend and sends the PROXY protocol v2 header first, with the address and port of the client and the address and port the client connected to, so the service in the overlay network sees the real client instead of an address of the swarm ingress.
- **F2 — Configuration from a file.** HAProxy reads `/etc/haproxy/haproxy.cfg`, which a swarm deployment provides as a Docker config. A configuration that HAProxy refuses stops the container with HAProxy's alert, which names the line.
- **F3 — Built-in configuration.** Without a configuration of its own, the image starts with one that answers the health check and forwards nothing.
- **F4 — Health check in the image.** The image carries a `HEALTHCHECK`: `/usr/bin/init --healthcheck` asks `GET /healthz` of the frontend `health` on `127.0.0.1:8404` and reports healthy only on the status 200. A configuration without that frontend reports unhealthy. A compose file or a swarm stack needs no healthcheck of its own.
- **F5 — Start without the services behind it.** A configuration that names its backend services by their Docker service name, with the resolver of Docker and `init-addr last,libc,none`, starts while a service is not deployed; the frontend of that service closes each connection, and every other frontend works.
- **F6 — Without root and without capabilities.** HAProxy runs as user `somebody`, uid 100, listens only on ports above 1024, and needs no capability and no writable root file system. The swarm publishes the public ports, such as 25, 80 and 443, with `mode: host` on those ports.
- **F7 — Log of every connection.** Each forwarded connection writes one line with the client address and port to the log of the container.
- **F8 — Check of a configuration.** Arguments of the container go to HAProxy: `-c` checks the configuration and ends, with status 0 for a valid one and with HAProxy's alerts and a status other than 0 for a refused one.
- **F9 — Swarm example.** `examples/swarm.cfg` forwards the public ports of the web, mail and directory images of the family to their PROXY ports, and is a valid configuration while none of those services exists.
- **F10 — Headless.** Only HAProxy, its libraries, the start program and the configuration are in the image: no shell, no busybox, no package manager.
- **F11 — Published for amd64 and arm64.** Every push builds the image natively for both architectures and publishes it under one tag on Docker Hub, with the reusable workflow of `mwaeckerlin/scratch`.
