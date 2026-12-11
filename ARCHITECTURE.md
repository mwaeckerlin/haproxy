# mwaeckerlin/haproxy architecture

| Entry | Value |
| --- | --- |
| Subject | Image `mwaeckerlin/haproxy`, its configuration, its build and its place in a Docker Swarm |
| Reader | Administrator, developer |
| Basis | Source, [FEATURES.md](FEATURES.md) and [TESTS.md](TESTS.md) of this repository |
| Date | 2026-12-11 |

## 1. Introduction and Goals

The image runs HAProxy in front of the services of a Docker Swarm. It takes the public TCP connections on the managers and forwards each one with the PROXY protocol v2 header, so the services see the real client address.

### 1.1 Requirements overview

HAProxy forwards every connection as TCP and sends the client address in the PROXY v2 header (F1). The configuration is the file `/etc/haproxy/haproxy.cfg`, a Docker config in the swarm (F2); the built-in one answers the health check only (F3). The image checks its own health (F4), starts while a backend service is missing (F5), runs as uid 100 without capabilities on ports above 1024 (F6), logs each connection with the client (F7), checks a configuration with `-c` (F8), ships a swarm example (F9), has no shell (F10) and is published for amd64 and arm64 (F11).

### 1.2 Quality goals

| Priority | Goal | Meaning here |
| --- | --- | --- |
| 1 | Correct client address | Every service behind it sees the address and port of the client |
| 2 | Security | No root, no capability, no shell, no writable file system |
| 3 | Statelessness | Any number of replicas, each built from the image and the config alone |

### 1.3 Stakeholders

| Role | Expectation |
| --- | --- |
| Administrator | Writes the configuration, deploys the service, relies on the health check |
| Service behind it | Receives the PROXY v2 header on its PROXY port |
| Developer | Changes the image and runs `npm test` |

## 2. Architecture Constraints

### 2.1 Technical constraints

The runtime image starts from `mwaeckerlin/scratch` and has no shell, so a compiled program, `init.cpp`, starts HAProxy and answers the health check. HAProxy comes from the package distribution of Alpine through `mwaeckerlin/very-base`. Docker Swarm publishes a port either through the ingress network, which replaces the client address, or with `mode: host` on the node that runs the container.

### 2.2 Organisational constraints

The rules of the image family apply: `master` is the only branch, a version number is never written into a Dockerfile, the container never runs as root and gets no capability without a decision of the owner, and every image is built and published by the reusable workflow `docker-image.yml` of `mwaeckerlin/scratch`.

## 3. Context and Scope

### 3.1 Business context

![Business context](haproxy-context.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml haproxy-context
left to right direction
actor "Client" as client
actor "Administrator" as admin
package "mwaeckerlin" {
  component "mwaeckerlin/haproxy" as haproxy
  component "Service with a PROXY port" as service
}
admin --> haproxy : haproxy.cfg as Docker config
client --> haproxy : TCP, public port
haproxy --> service : TCP with PROXY v2 header
@enduml
```

</details>

### 3.2 Technical context

| Interface | Protocol or form | Direction | Features |
| --- | --- | --- | --- |
| Ports above 1024 of the configuration | TCP | in | F1, F6 |
| PROXY port of each service | TCP with PROXY v2 header | out | F1, F5 |
| `/etc/haproxy/haproxy.cfg` | HAProxy configuration | in | F2, F3, F9 |
| `127.0.0.1:8404`, `/healthz` | HTTP | in | F4 |
| Standard output | `tcplog` lines | out | F7 |

## 4. Solution Strategy

- HAProxy works in TCP mode and adds `send-proxy-v2` to every server, so the services decide on the client address themselves.
- The configuration is a file, which a swarm distributes as a Docker config; the image has no environment variables and no state.
- Every port inside the container lies above 1024, and Docker maps the public ports with `mode: host`, so no capability is needed.
- A backend service is found through the DNS of Docker at runtime, so the order of deployment does not matter.

## 5. Building Block View

### 5.1 Image

![Building blocks](haproxy-building-blocks.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml haproxy-building-blocks
package "mwaeckerlin" {
  package "image mwaeckerlin/haproxy" {
    component "/usr/bin/init" as init
    component "/usr/sbin/haproxy" as haproxy
    file "/etc/haproxy/haproxy.cfg" as cfg
  }
  artifact "mwaeckerlin/scratch" as scratch
  artifact "mwaeckerlin/very-base" as verybase
}
package "Alpine" {
  artifact "package haproxy" as package
}
init --> haproxy : execv
haproxy --> cfg : reads
verybase --> package : apk add
package --> haproxy : binary and libraries
scratch --> init : runtime base
@enduml
```

</details>

| Block | Responsibility |
| --- | --- |
| `/usr/bin/init` | Starts `haproxy -W -db -f /etc/haproxy/haproxy.cfg` with its arguments, or answers `--healthcheck` |
| `/usr/sbin/haproxy` | Master and worker process, forwards the connections |
| `/etc/haproxy/haproxy.cfg` | Built-in configuration, replaced by the Docker config |

## 6. Runtime View

### 6.1 Start

`init` replaces itself with HAProxy. The master reads the configuration; a refused configuration ends the container with an `[ALERT]`. The worker binds the frontends, resolves the backend services through `127.0.0.11` and starts the checks of the servers.

### 6.2 Connection

A client connects to a public port of a manager. Docker passes the connection to the HAProxy port of the container on that node, with the client address unchanged. HAProxy connects to the PROXY port of the service, writes the PROXY v2 header with the client and the destination address and port, and then forwards the data in both directions. At the end of the connection it writes one log line.

### 6.3 Health check

Docker runs `/usr/bin/init --healthcheck` every 30 seconds. It sends `GET /healthz` to `127.0.0.1:8404`, where the frontend `health` answers status 200 through `monitor-uri`.

## 7. Deployment View

![Deployment](haproxy-deployment.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml haproxy-deployment
left to right direction
actor "Client" as client
node "Swarm manager" {
  component "haproxy\n(global, mode: host)" as haproxy
}
node "Swarm node" {
  component "postfix\nPROXY port 10025" as postfix
  component "reverse-proxy\nPROXY port 18443" as rp
}
client --> haproxy : 25, 443
haproxy --> postfix : overlay network, PROXY v2
haproxy --> rp : overlay network, PROXY v2
@enduml
```

</details>

The service runs once on every manager (`mode: global`, constraint `node.role == manager`). The PROXY ports of the services stay unpublished in the overlay network.

## 8. Cross-cutting Concepts

### 8.1 Rights

The container runs as `somebody`, uid 100, with `cap_drop: [ALL]` and a read-only root file system. The configuration carries no `user`, `group` or `chroot`, which would need root.

### 8.2 Trust

A service believes the address in the PROXY header of any peer that reaches its PROXY port, unless it limits the peers with a list of trusted networks (`PROXY_TRUSTED_NETWORKS` of the family). Only HAProxy may therefore reach those ports.

## 9. Architecture Decisions

### 9.1 Ports above 1024

HAProxy listens on the public port plus 10000 (25 on 10025, 443 on 10443), and Docker maps the public ports with `mode: host`. Listening on 25 or 443 in the container would need root or the capability `NET_BIND_SERVICE`.

### 9.2 PROXY protocol version 2

Every server sends version 2. The PROXY listeners of `mwaeckerlin/openldap` (slapd) and `mwaeckerlin/bind` (BIND) read only version 2, and the other images of the family read both versions.

## 10. Quality Requirements

| Goal | Scenario | Test |
| --- | --- | --- |
| Correct client address | A client connects; the backend reads its address and port in the v2 header | send_proxy_v2_carries_client_address |
| Security | The container runs as uid 100 without capabilities on a read-only root file system, accepts no port up to 1024 and has no shell | runs_as_somebody_uid_100, no_capability_read_only, listens_only_above_1024, no_sh |
| Statelessness | A replica starts from the image and its configuration alone, also while a backend service is missing | default_config_healthy, forward_config_healthy_with_absent_backend |

## 11. Risks and Technical Debt

### 11.1 Health checks of the servers

Every server check opens a connection with a PROXY header on the PROXY port of the service, every 10 seconds in the example. A service that logs every connection writes one line per check.

### 11.2 UDP

HAProxy forwards TCP only. DNS over UDP and other UDP services need another way into the swarm.

## 12. Glossary

| Term | Meaning |
| --- | --- |
| PROXY protocol v2 | Binary header that a proxy writes at the start of a TCP connection, with the address and port of the client and of the destination |
| PROXY port | Port of a service that accepts only connections with a PROXY header, its regular port plus 10000 |
| `mode: host` | Publication of a swarm port directly on the node that runs the container, without the ingress network |
| Docker config | File that a swarm stores and mounts read-only into the containers of a service |
