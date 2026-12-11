# HAProxy

**Hand the real client address to every service of a Docker Swarm.**

`mwaeckerlin/haproxy` runs HAProxy without root, without capabilities and without a shell on `mwaeckerlin/scratch`. It forwards the public TCP ports of a swarm to the services in the overlay network and sends each connection the PROXY protocol v2 header with the address of the client.

The ingress network of Docker Swarm replaces the client address with an address of the ingress network (moby/moby#25526). A mail server then checks SPF and blocklists against that address, and a web server logs it for every visitor. A HAProxy that runs on the managers, publishes the ports with `mode: host` and passes the client address in the PROXY header gives every service the real client again. The images of the family accept that header on their PROXY port, the regular port plus 10000, with `PROXY_PROTOCOL=yes`.

## Operators

### Configuration

HAProxy reads `/etc/haproxy/haproxy.cfg`. In a swarm, that file is a Docker config. No environment variable changes the behaviour of the image.

The built-in configuration answers the health check and forwards nothing. [`examples/swarm.cfg`](examples/swarm.cfg) forwards the public ports of the family's web, mail and directory images:

| Public port | HAProxy listens on | Forwarded to |
| --- | --- | --- |
| 80, 443 | 10080, 10443 | `reverse-proxy:18080`, `reverse-proxy:18443` |
| 25, 587, 465 | 10025, 10587, 10465 | `postfix:10025`, `postfix:10587`, `postfix:10465` |
| 110, 143, 993, 995, 4190 | 10110, 10143, 10993, 10995, 14190 | `dovecot:10110`, `dovecot:10143`, `dovecot:10993`, `dovecot:10995`, `dovecot:14190` |
| 389, 636 | 10389, 10636 | `openldap:10389`, `openldap:10636` |

Each backend is named after its service and port, because HAProxy 3.3 and later refuse a backend with the name of a frontend. Every backend server carries `send-proxy-v2`, the resolver of Docker (`127.0.0.11`) and `init-addr last,libc,none`, so HAProxy starts while a service is not yet deployed and finds it once it runs; until then its frontend closes each connection. Every configuration keeps the frontend `health` on `127.0.0.1:8404`, which the health check of the image asks.

A configuration that HAProxy refuses stops the container with HAProxy's `[ALERT]`, which names the file and line. Arguments of the container go to HAProxy: `-c` checks the configuration the container has and ends, with status 0 and no output for a valid one, and with the alerts for a refused one. For the built-in configuration:

```bash
docker run --rm mwaeckerlin/haproxy -c
```

### Swarm stack

```yaml
services:
  haproxy:
    image: mwaeckerlin/haproxy
    configs:
      - source: haproxy
        target: /etc/haproxy/haproxy.cfg
    cap_drop: [ALL]
    read_only: true
    ports:
      - {target: 10080, published: 80, protocol: tcp, mode: host}
      - {target: 10443, published: 443, protocol: tcp, mode: host}
      - {target: 10025, published: 25, protocol: tcp, mode: host}
    networks: [proxy]
    deploy:
      mode: global
      placement:
        constraints: [node.role == manager]

configs:
  haproxy:
    file: ./haproxy.cfg

networks:
  proxy:
    driver: overlay
```

The services behind it join the network `proxy` with `PROXY_PROTOCOL=yes`, and their PROXY ports stay unpublished: a PROXY port believes the address in the header, so only HAProxy may reach it. A changed configuration needs a new config name, because a swarm config cannot change; the service update then starts new containers with it.

### Ports

HAProxy listens inside the container only on ports above 1024, so it binds them without root and without the capability `NET_BIND_SERVICE`. Docker on each manager maps the public port to the HAProxy port, with `mode: host` and without the ingress network. Port 8404 answers the health check on `/healthz` and listens on `127.0.0.1` only, so no other container reaches it.

### User and rights

The container runs as user `somebody`, uid 100, group `somebody`, gid 1000. It needs no capability, no writable file system and no volume: `cap_drop: [ALL]` and `read_only: true` stand in the example. A Docker config is readable by every user of the container by default (mode 0444), so uid 100 reads it.

### Health check

The image carries a `HEALTHCHECK` (every 30 s, timeout 5 s, three retries): `/usr/bin/init --healthcheck` sends `GET /healthz` to `127.0.0.1:8404` and reports healthy only on status 200. A configuration without the frontend `health` reports unhealthy. To check by hand:

```bash
docker exec <container> /usr/bin/init --healthcheck
```

### Logs

Each forwarded connection writes one line in the `tcplog` format to the log of the container, beginning with the client address and port: `docker service logs <stack>_haproxy`. The health frontend logs only failed requests.

## Development

```bash
npm test
```

1. **Docs contract** (`tests/docs-contract.sh`) — every feature of [FEATURES.md](FEATURES.md) has a test in [TESTS.md](TESTS.md).
2. **Pipeline contract** (`tests/pipeline-contract.sh`) — no npm script builds the product image, so the pipeline tests the image of its build step. The e2e runner builds its images under the tag of the checkout, which the build cache of that step serves.
3. **Functional e2e** (`tests/run.sh`, via `tests/docker-compose.yml`) — the built-in configuration turns healthy; a configuration in the form of the swarm forwards a connection with a PROXY v2 header that carries the address and port of the client, closes the frontend of an absent service and logs the client; the health check fails without the frontend `health`; a broken configuration stops with HAProxy's alert; `-c` checks a configuration and `examples/swarm.cfg` is valid; the container runs as uid 100 without capabilities on a read-only root file system, accepts connections on no port up to 1024, and has no shell and no package manager. The backend `peer`, the client and the port scan are small Python programs in `tests/peer`.

[TESTS.md](TESTS.md) lists every test, [ARCHITECTURE.md](ARCHITECTURE.md) describes the build and the deployment.

## Internals

The image is built in the stages of its siblings `mwaeckerlin/redis` and `mwaeckerlin/ssh-jump`:

1. **`init`** — compiles `init.cpp` statically. Without arguments it replaces itself with `haproxy -W -db -f /etc/haproxy/haproxy.cfg` and appends its own arguments; with `--healthcheck` it asks the health frontend.
2. **`build`** — installs the HAProxy package of Alpine on `mwaeckerlin/very-base` and collects `haproxy`, its shared libraries, the init and the built-in configuration.
3. **runtime** — `FROM mwaeckerlin/scratch` with only those files, `USER somebody`, `ENTRYPOINT ["/usr/bin/init"]`.

HAProxy runs in master-worker mode (`-W`) in the foreground (`-db`); the configuration has no `user`, `group` or `chroot`, which would need root.
