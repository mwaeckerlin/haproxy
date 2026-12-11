# Tests

Register of all tests, sorted by the [FEATURES.md](FEATURES.md) number each test covers. `npm test` runs everything; the guard `tests/docs-contract.sh` fails when a feature has no test entry here. Each group runs as a whole: `npm run test:docs`, `npm run test:pipeline`, `npm run test:e2e`; the e2e runner has no prerequisites besides the base images `mwaeckerlin/very-base`, `mwaeckerlin/scratch` and `python`. Each test name below is its ID in the output of the runner.

Limitation: the e2e stack is a compose network, so the client address in the header is the address of the client container. That the ingress network of a swarm is bypassed with `mode: host` is a property of Docker and not measured here.

## E2E (`tests/run.sh` against `tests/docker-compose.yml`)

- **F1** `tests/run.sh` › send_proxy_v2_carries_client_address — a client connects to port 10025 of `forward`; the backend `peer` reads a PROXY protocol v2 header whose source is the address and port of the client socket, which differ from the address of haproxy, and whose destination port is 10025.
- **F1** `tests/run.sh` › peer_refuses_connection_without_header — control case: a direct connection to `peer` without a header is answered `NO PROXY V2 HEADER`, so the answer of the case above comes from the header of haproxy.
- **F2** `tests/run.sh` › broken_config_stops_with_alert — a configuration with an unknown keyword stops the container with a status other than 0 and an `[ALERT]` that names the keyword.
- **F3** `tests/run.sh` › default_config_healthy — the image with its built-in configuration turns healthy from its own `HEALTHCHECK`, without a compose healthcheck.
- **F4** `tests/run.sh` › default_config_healthy, healthcheck_passes_with_health_frontend, healthcheck_fails_without_health_frontend — the check passes with the frontend `health`, and on a running haproxy whose configuration lacks it, it fails with `nothing answers on 127.0.0.1:8404`.
- **F5** `tests/run.sh` › forward_config_healthy_with_absent_backend, absent_backend_closes_connection — a configuration with a backend service that does not exist starts and turns healthy; a connection to its frontend is closed by haproxy without an answer and before the 10 s timeout of the client, while the other frontend forwards (send_proxy_v2_carries_client_address).
- **F6** `tests/run.sh` › runs_as_somebody_uid_100, no_capability_read_only, listens_only_above_1024 — the image user is `somebody`, `/etc/passwd` gives it uid 100, every process of the container runs as uid 100; the forwarding container runs with `CapAdd` empty, `CapDrop` `ALL`, `no-new-privileges:true` and a read-only root file system; a scan of the ports 1 to 10200 from the client finds exactly 10025 and 10143 open on the forwarding container and none on the container with the built-in configuration, whose health frontend listens on 127.0.0.1.
- **F7** `tests/run.sh` › log_names_client_address — the log of `forward` holds a line with the address and port of the client of the forwarded connection.
- **F8** `tests/run.sh` › argument_c_checks_configuration — `-c` as argument of the container ends with status 0 and no alert for the built-in configuration, and with a status other than 0 and the alert that names the unknown keyword for a broken one.
- **F9** `tests/run.sh` › swarm_example_is_valid — `examples/swarm.cfg` in the image passes `-c` with status 0 and no alert while none of its backend services exists (regression: HAProxy 3.3 and later refuse a backend with the name of a frontend).
- **F10** `tests/run.sh` › no_sh, no_busybox, no_bash, no_apk — the image has no shell, no busybox and no package manager (docker reports status 127).

## Workflow contract

- **F11** `tests/pipeline-contract.sh` › test_reads_built_image — no npm script named `test` or `test:*`, no pre or post script and no script they call with `npm run` builds an image, so the test step of the pipeline tests the image of its build step.
- **F11** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` — the reusable workflow selects exactly the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.

## Docs contract

- **F1** to **F11** `tests/docs-contract.sh` › FEATURES.md_exists, TESTS.md_exists, unique_feature_numbers, every_feature_tested, no_dangling_references, no_skipped_tests — every feature has a test entry here, and no test is skipped.
