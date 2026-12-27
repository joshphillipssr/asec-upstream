<div align="center">

<img src="web/public/logo.svg" width="84" alt="ASEC logo" />

# ASEC

**Self-hosted vulnerability management and security posture console.**

Agent-assisted assessment with an asset model, a findings register, and evidence that
outlives the session.

[![Release](https://img.shields.io/github/v/release/JoshSr-AI/aegis-secops-console?label=release)](https://github.com/JoshSr-AI/aegis-secops-console/releases)
[![License](https://img.shields.io/github/license/JoshSr-AI/aegis-secops-console)](LICENSE)

</div>

---

ASEC is a self-hosted console for running authorised security assessments and for keeping
what you learn in a form an engineering team can act on. An LLM plans the work and drives
the tools; the platform supplies the parts that must not be improvised — a scope model, an
approval gate, evidence capture, budgets, a complete audit trail, and a findings register
that keeps its receipts.

It is one Go binary with the web UI embedded, backed by PostgreSQL. Bring your own model
endpoint (a hosted provider, a relay, or a local runtime), or configure profiles in the UI.

- **Scope first.** Companies, scopes and assets define what may be looked at. Anything
  outside the declared scope is not explored, and the decisions are recorded.
- **Autonomy with brakes.** Approvals, argv-prefix rules, per-task and per-intent budgets,
  a request-pacing governor, and prompt-injection framing on tool output.
- **Evidence, not chat logs.** A recording proxy captures real traffic; findings, evidence
  quotes and re-tests are bound to the exact request and response that justify them.
- **Two linked graphs.** A shared asset graph says *what exists*; a per-task exploration
  graph says *what was tried, what it produced, and why*.
- **Least privilege by construction.** Agent processes run as an unprivileged executor and
  the server refuses to start until it has proved they cannot reach its secrets.

---

## Table of contents

- [What it does](#what-it-does)
- [Architecture at a glance](#architecture-at-a-glance)
- [Deployment shape](#deployment-shape)
- [Configuration: the environment-variable contract](#configuration-the-environment-variable-contract)
- [Startup self-test: agent isolation (fail-closed)](#startup-self-test-agent-isolation-fail-closed)
- [At-rest encryption and `secret.key`](#at-rest-encryption-and-secretkey)
- [Build, run and verify locally](#build-run-and-verify-locally)
- [Operating an instance](#operating-an-instance)
- [Development](#development)
- [Responsible use](#responsible-use)
- [Licence and lineage](#licence-and-lineage)

---

## What it does

### Asset and scope management

The asset model is the backbone of the console. Companies own scopes; scopes contain
domains, subdomains, addresses, services and endpoints. Assets are shared across tasks
and deduplicated by the scope they belong to, with containment from domain down to
endpoint.

A **coverage ledger** sits on top of it: in-scope assets are marked as examined or not,
and each one links back to the intents, facts and findings that touched it, so "what did
we actually look at?" is a query rather than an estimate.

The API surface is `/api/companies`, `/api/companies/{id}/scope`, `/api/assets` and
`/api/tasks/{id}/scope`.

### Findings register

Findings are records, not chat messages. Each one carries a severity, a vulnerability
class, a confidence level, a verification status and a note. They deduplicate on write,
they keep a status workflow, they link to the assets that justify them, and they can be
re-tested and exported (Markdown, CSV, JSON).

A finding only becomes `verified` when bound proof and verbatim evidence quotes support
it; the report and the export show each finding's proof strength next to its status.

### Evidence capture

- A **recording MITM proxy** on `:8788` with a generated CA records the HTTP(S) traffic
  the platform and its agents produce. HAR import and export are supported, along with
  rewrite rules, retention sweeps and replay of a recorded request.
- A **browser extension** (`extension/`) captures traffic from authenticated sessions:
  load it unpacked, point it at the console, start the capture, and the exchanges land in
  the same traffic store.
- **Evidence snapshots** are bound to findings and stored encrypted at rest; pruning the
  raw capture does not remove the receipts a finding depends on.

### MCP-driven tooling and agent sessions

- **MCP servers** registered in the console become tools. Both stdio servers (spawned as
  child processes) and HTTP/SSE transports are supported, with health checks and tool
  discovery.
- **A stdio server's binary has to be inside the console image.** The console starts a
  stdio server by running its command as a child process, so the binary has to exist
  where the console runs. An HTTP(S) URL is not a substitute for a server that only
  speaks stdio: the optional reverse-engineering server (`rea`) states that HTTP(S) URL
  sources are unsupported, so the image ships the server itself, together with the
  JDK and the Ghidra installation the native-analysis tooling needs.
- **Register the browser server against the stable browser path.** When you register a
  browser MCP server yourself, give it `--executable-path /opt/asec/chromium`. Never
  point it at a versioned path under `/root/.cache/ms-playwright`: that directory is
  named after the Playwright revision and moves with every Playwright bump, so a
  registration made against it goes stale on the next upgrade.
- **`cmd/asec-mcp-server`** exposes a running console over the Model Context Protocol
  (JSON-RPC 2.0, stdio) so external clients and IDEs can inspect tasks, coverage,
  findings and reports, and can launch tasks and re-tests.
- **Skills** (`skills/`) are reusable playbooks loaded from the skill directory; the
  workspace gives an agent a filesystem it can use.
- **Sessions and conversations** are first-class: an operator can pause a run, steer it,
  hand a question back to a human mid-run, and read the transcript afterwards.

### Operating principles

| Principle | What it means in practice |
|---|---|
| Scope first | The declared scope is the denominator. Nothing outside it is explored. |
| Human in the loop | Tool calls can require approval, by string, regex or exact argv prefix. |
| Evidence over assertion | A finding is only as good as the request/response behind it. |
| Least privilege | Agent processes are a separate, unprivileged identity with no access to the server's secrets. |
| Model agnostic | Anthropic, OpenAI, OpenAI-compatible relays, a gateway, or a local runtime — with failover. |

---

## Architecture at a glance

```
    operator browser / MCP client
                 │
                 │  HTTP  :8787   (API + embedded web UI)
        ┌────────▼──────────┐          ┌───────────────────┐
        │   asec (Go)       │─────────▶│   PostgreSQL 16   │
        │  UI embedded via  │          │  asset graph      │
        │  go:embed         │          │  exploration graph│
        └────────┬──────────┘          │  findings, traffic│
                 │                     └───────────────────┘
                 │  HTTP(S) :8788  (recording proxy, generated CA)
                 ▼
            target systems
```

| Package | Responsibility |
|---|---|
| `cmd/asec` | Process entry point: flags (`-addr`, `-data`, `-proxy`), startup configuration snapshot, signal handling, graceful drain. |
| `config` | Resolves the config file and the environment. `Path`, `Load`, `PostgresDSN`, `SkillDir`, `KeyDir`, `Redact`. The environment wins over the file. |
| `db` | All persistence. AES-256-GCM secret columns in `secrets.go`. |
| `agent` | The LLM roles and the tool set: goals, planner, worker, main agent, re-tester. |
| `server` | The HTTP API and the orchestration engine, JWT authentication, the event stream. |
| `traffic` | The recording proxy: MITM, replay, rewrite rules, body archive, retention. |
| `evidence` | The evidence store: persisted request/response snapshots bound to findings. |
| `intercept` | The approval gate: judge, argv grammar, target gate, pins, risk scoring. |
| `egress` | The request-pacing governor: per-host token bucket, jitter, in-flight caps, backoff. |
| `llmpool` / `llmrec` | Provider pool with rotation and failover; usage and raw-wire recorder. |
| `mcphttp` | The MCP client for HTTP/SSE transports. |
| `notify` | Outbound notifications (email, webhook, chat platforms) with masking and SSRF guards. |
| `report` | Deliverable rendering: Markdown, CSV, JSON. |
| `sidequestion` | Operator Q&A: asks a human mid-run and suspends the intent until answered. |

The frontend lives in `web/` (Next.js) and is embedded into the binary by
`server/webui_embed.go`.

### Ports

| Port | Service | Notes |
|---|---|---|
| `8787` | Console HTTP API and web UI | `-addr`. Inside the container it binds all interfaces; Compose publishes it on `127.0.0.1` by default. |
| `8788` | Traffic recording proxy | `-proxy`. An empty value disables the proxy. |
| `8789` | Sandbox runner API | A separate service (`asec-runner`), not the console. |

---

## Deployment shape

### The image

| | |
|---|---|
| Image reference | `ghcr.io/joshsr-ai/aegis-secops-console` |
| Module path | `github.com/JoshSr-AI/aegis-secops-console` |
| Binary in the image | `/app/asec` |
| `ENTRYPOINT` | `/app/start.sh` |
| `CMD` | `-addr :8787 -proxy :8788` |
| Declared volumes | `/app/data`, `/app/keys` |
| Exposed ports | `8787`, `8788` |
| Licence | AGPL-3.0 — see [Licence and lineage](#licence-and-lineage) |

### Dockerfile stages

The image is built from source in five stages. A fresh `git clone` builds it; no
prebuilt binary is needed in the build context.

| Stage | Base | What it does |
|---|---|---|
| `web` | `node:22-bookworm-slim` | Builds the Next.js static export that is embedded in the binary. |
| `build` | `golang:1.26.12-bookworm` | Compiles the binary through `build.sh`. Build args: `ASEC_VERSION`, `ASEC_REVISION`, `TARGETOS`, `TARGETARCH`. The binary is CGO-free and cross-compiles from the build platform. |
| `tools` | `debian:bookworm-slim` | Stages the third-party toolset (nuclei, httpx, subfinder, katana, ffuf, dalfox, sqlmap) with a SHA-256 pinned per asset and per architecture, and bakes a pinned nuclei template set. |
| `rea-runtime` | `eclipse-temurin:21-jdk` | The JDK and Ghidra 12.2 used by the optional static-analysis tooling. Ghidra is unpacked to `/opt/ghidra`; the JDK is copied to `/opt/java/openjdk`, `JAVA_HOME` points there, and its `bin` is on `PATH` next to Ghidra's `support` directory. The stage is pinned to the multi-architecture index digest and built for the **target** platform, so the same pin serves `linux/amd64` and `linux/arm64` and the JDK that ships in the image can run on it. |
| final | `python:3.12-slim-bookworm` | The runtime image: the compiled binary, the tools, Node 22, Playwright and Chromium, the optional analysis runtime, and the operator tooling. |

The final stage also creates the unprivileged executor account (`asec-exec`, uid 10001,
gid 10001), creates `/app/keys` with mode `0700`, and strips every setuid and setgid bit
from the image so an agent process cannot regain privileges.

Three paths are stable by construction and worth knowing:

- `/opt/asec/chromium` — a symlink to the Chromium build Playwright installed, so a
  browser tool can be registered without depending on a Playwright revision number or
  on the architecture. It is created after the browsers path is declared, so it always
  resolves against the image's own Playwright cache.
- `/opt/java/openjdk` — the JDK copied out of the analysis stage. `JAVA_HOME` points at
  it and its `bin` is on `PATH`.
- `/opt/ghidra/support` — on `PATH` next to the JDK, so the optional static-analysis
  tools resolve without further configuration.

### The supervisor

`/app/start.sh` is a small POSIX supervisor and it is the container's `ENTRYPOINT`:

- it forwards `SIGTERM`/`SIGINT` to the child, because `docker stop` signals only PID 1
  and without the forwarding the child would be hard-killed ten seconds later, cutting
  running work off mid-flight;
- after a non-zero exit it restarts the child with an exponential backoff (1, 2, 4 … up
  to 60 seconds);
- when the child exits with code `0`, the supervisor exits too.

### Compose services

`docker-compose.yml` defines:

| Service | Image / build | Role |
|---|---|---|
| `postgres` | `postgres:16-alpine` | The database. `POSTGRES_HOST_AUTH_METHOD=scram-sha-256`, so a container that connects without the password is refused — the isolation self-test relies on that. |
| `asec` | built from this checkout (`asec:local`) | The console. Depends on `postgres` and `asec-runner` being healthy. |
| `asec-runner` | `Dockerfile.runner` (`asec-runner:local`) | Starts the disposable per-task worker containers and holds the Docker socket. |
| `asec-worker` | `Dockerfile.worker` (`asec-worker:local`) | Build-only profile. The runner instantiates it per task. |
| `asec-egress-proxy` | `Dockerfile.egress-proxy` (`asec-egress-proxy:local`) | Build-only profile. The per-task egress proxy. |

The two build-only services are behind the `build-only` profile. A plain
`docker compose up -d --build` does not build them, and the first task then fails with
`No such image: asec-egress-proxy:local`. Build them explicitly.

### Volumes

| Service | Host path | Container path | Notes |
|---|---|---|---|
| `asec` | `./data` | `/app/data` | The runtime data directory: traffic index, task files, transcripts, workspace. |
| `asec` | `./keys` | `/app/keys` | `jwt.key` and `secret.key`. Kept out of `data/`, which the file manager browses. **Must be root-owned and mode `0700`** — see the isolation self-test below. |
| `asec` | `./skills` | `/app/skills` | Overrides the image's built-in skills; edits need no rebuild. |
| `asec-runner` | `./data/tasks` | `/app/data/tasks` | The task workspaces. |
| `asec-runner` | `./data/egress-audit` | `/app/data/egress-audit` | The egress audit log. |
| `asec-runner` | `./skills` | `/app/skills:ro` | Read-only, so sandboxed commands see the same skills as the panel. |
| `postgres` | `pgdata` (named volume) | `/var/lib/postgresql/data` | The database. |

The key directory is deliberately **not** mounted into the runner. The runner only needs
the host path of the key directory, so it can refuse an extra bind that resolves into it.

> **Do not override the console service's `command:` or `entrypoint:`.** The console must
> be started through `/app/start.sh`, the image's `ENTRYPOINT`, which is a supervisor: it
> forwards `SIGTERM` to the console and restarts it with a backoff after a crash.
> Overriding the command breaks that in two ways:
>
> - Compose's `command:` replaces the image's `CMD` — the console's own argument list
>   `-addr :8787 -proxy :8788` — wholesale, so every flag you do not repeat is
>   silently dropped. The recording proxy then falls back to its built-in default,
>   `127.0.0.1:8788`, which inside the container binds the loopback interface only, and
>   the other containers can no longer reach it.
> - An override that puts the console in front of the supervisor instead of behind it
>   takes the supervisor out of the chain, and with it the `SIGTERM` forwarding and the
>   crash-restart loop: `docker stop` then hard-kills the console ten seconds later
>   instead of draining it, and a crash leaves it down until the container is restarted.
>
> Publish the console on a different host port by remapping the published ports — the
> Compose file maps `${ASEC_BIND_ADDR:-127.0.0.1}:8787:8787` and `127.0.0.1:8788:8788` —
> and leave the image's own entrypoint and command alone.

### Networks

| Network | Type | Purpose |
|---|---|---|
| `runner-net` | internal | The console and the runner. |
| `capture-net` | internal | Chained task proxies reach the recording proxy on `:8788` here. |
| `egress-net` | bridge | Named by `ASEC_EGRESS_NET`. The panel stays off it, so an attached container cannot reach the console's ports. |

---

## Configuration: the environment-variable contract

> **The platform's own settings are all prefixed `ASEC_`.** This is the single most
> common silent-failure mode: a typo, or a variable inherited from a different
> product's `.env`, produces a server that starts and then behaves as if the setting
> had never been made — an unknown `ASEC_` variable is ignored without a warning. The
> lists below were read out of `config/config.go`, `cmd/asec/main.go`,
> `db/secrets.go`, `agent/`, `egress/`, `sandbox/`, `server/` and `agent/budget.go` in
> this tree. A short list of variables that are **not** `ASEC_`-prefixed but are read
> anyway (the model providers' own credentials, the egress overlay, the trace
> exporter) is at the end of this section.

Precedence is: **environment → `config.json` → built-in default**. The config file is
found at `ASEC_CONFIG`, then `./config.json`, then `config.json` next to the executable.

### Database

| Variable | Effect | Notes |
|---|---|---|
| `ASEC_PG_DSN` | The whole connection string, used verbatim. | Overrides the parts form below. It is **not** rewritten, so it must carry its own escaping. |
| `ASEC_PG_HOST` | Database host. | Assembled into a DSN; the password is percent-encoded for you. |
| `ASEC_PG_PORT` | Database port. | Must be a TCP port; a non-numeric or out-of-range value is a startup error. |
| `ASEC_PG_USER` | Database user. | |
| `ASEC_PG_PASSWORD` | Database password. | Passed as a raw value and encoded when the DSN is assembled — use this instead of `ASEC_PG_DSN` when the password contains `/ ? % @ :` or a space. |
| `ASEC_PG_DBNAME` | Database name. | |
| `ASEC_PG_SSLMODE` | TLS mode for the connection. | `disable` by default when the parts form is used. |
| `ASEC_PG_CONNECT_TIMEOUT` | Bound on each connection attempt. | A Go duration (`30s`, `2m`) or a number of seconds. Default `15s`. |

There is **no built-in fallback**: if neither the environment nor the config file
supplies a database configuration, startup fails with an error naming the config path
it inspected, rather than connecting to something unexpected.

### Keys and secrets

| Variable | Effect | Notes |
|---|---|---|
| `ASEC_JWT_KEY_DIR` | The directory that holds `jwt.key` and `secret.key`. | The image sets it to `/app/keys`. When unset, the server uses `<binary dir>/keys` — or `<binary dir>` itself when a key file is already there, so an older install keeps working. |
| `ASEC_SECRET_KEY` | The at-rest encryption key, as 32 bytes in base64 or hex. | Overrides `<key dir>/secret.key`. See [At-rest encryption](#at-rest-encryption-and-secretkey). |
| `ASEC_CONFIG` | Path to `config.json`. | |
| `ASEC_SKILL_DIR` | The skills directory. | Overrides `skill_dir` in the config file and `<binary dir>/skills`. |

> **`ASEC_JWT_KEY` is not a server variable.** The server never reads it. It appears in
> exactly one place in this tree — `scripts/benchmark/run_bench.py`, which uses it to
> mint a token from the server's `jwt.key` for a benchmark run — and it is not a
> substitute for `ASEC_JWT_KEY_DIR`.

### Trust boundary, network and pacing

| Variable | Effect | Default |
|---|---|---|
| `ASEC_TRUSTED_PROXIES` | Comma-separated IPs/CIDRs whose `X-Forwarded-For` the login rate limiter trusts. | Empty trusts none. An invalid entry is a startup error. |
| `ASEC_FRAME_ANCESTORS` | The `frame-ancestors` allowlist for the CSP header. | Empty. |
| `ASEC_UNTRUSTED_BOUNDARY` | The nonce-framing of tool output, so the model treats a tool result as data rather than as instructions. | **On.** `0`, `false`, `off` or `no` disables it. |
| `ASEC_UPDATE_CHECK` | The release update check against the public releases API. | **Off.** Only `1`, `true`, `on` or `yes` enables it; unset, no request is made at all. |
| `ASEC_NOISE_PROFILE` | Request pacing toward targets: `off`, `quiet`, `balanced`, `aggressive`. | `off` (strict passthrough). An unknown value warns and falls back to `off`. |
| `ASEC_TARGET_USER_AGENT` | The user agent set on requests that carry none. | Only applied by a non-`off` noise profile. A value with a control character is ignored. |
| `ASEC_TARGET_BACKOFF` | Backs off when a target answers with a rate limit. | On by default while traffic capture is active. `0`, `false`, `off` or `no` disables it. |
| `ASEC_NOT_FOUND_STORM` | How many consecutive "not found" answers mark a sterile path sweep. | `400`; `0` or `off` disables it. |
| `ASEC_SCOPE_DOMAINS` / `ASEC_SCOPE_CIDRS` | The domain and CIDR allowlist enforced by the egress proxy. | Comma-separated. |
| `ASEC_DNS_RESOLVERS` | The resolvers used for DNS enrichment: unset uses the deployment's own resolvers, `off` disables enrichment entirely, otherwise a comma-separated list of `IP`, `IP:port` or `host:port` entries. | |

### Model provider

| Variable | Effect | Notes |
|---|---|---|
| `ASEC_LLM_PROVIDER` | `anthropic`, `openai`, `openai-responses`, `ollama`, `bedrock-gateway`. | Unset, the provider is inferred from whichever key is present. |
| `ASEC_LLM_MODEL` | The model identifier. | Defaults per provider. |
| `ASEC_LLM_BASE_URL` | The endpoint. | Optional; a local runtime defaults to `localhost:11434/v1`. |
| `ASEC_LLM_PROXY` | A proxy URL for model calls (`http`, `https`, `socks5`). | Optional. |
| `ASEC_LLM_API_KEY` | The credential for the gateway provider. | The other providers use their own variable (below). |
| `ASEC_LLM_CUSTOM_HEADERS` | Extra headers for the gateway provider. | |
| `ASEC_LLM_STREAM` | Streaming responses. | On by default; `false`, `0` or `off` switches it off. |
| `ASEC_LLM_PRIVATE_ENDPOINTS` | `host:port` values the model-list fetch may reach on private addresses. | |
| `ASEC_LLM_REQUEST_TIMEOUT`, `ASEC_LLM_RESPONSE_HEADER_TIMEOUT`, `ASEC_LLM_STREAM_IDLE_TIMEOUT` | Timeouts on model calls. | |

Two provider credentials are **not** `ASEC_`-prefixed, because they are the providers'
own variables:

| Variable | Effect |
|---|---|
| `ANTHROPIC_API_KEY` | Credential for the Anthropic provider. |
| `OPENAI_API_KEY` | Credential for the OpenAI providers. |

### Budgets

Unset, `0` or an unparseable value means unlimited.

| Variable | Caps |
|---|---|
| `ASEC_TASK_BUDGET_TOKENS` | The token budget of a whole task (planner and workers together). |
| `ASEC_TASK_BUDGET_TURNS` | The turn budget of a whole task. |
| `ASEC_TASK_BUDGET_COST` (or `ASEC_TASK_BUDGET_USD`) | The cost budget of a whole task. |
| `ASEC_INTENT_BUDGET_TOKENS` | The token budget of one worker run. |
| `ASEC_INTENT_BUDGET_TURNS` | The turn budget of one worker run. |
| `ASEC_INTENT_BUDGET_COST` (or `ASEC_INTENT_BUDGET_USD`) | The cost budget of one worker run. |

Near the limit the task enters a forced wrap-up, and a worker is not started when the
remaining budget cannot cover it. Spend already recorded is restored after a restart.

### Agent isolation, browser and sandbox

| Variable | Effect | Default |
|---|---|---|
| `ASEC_ALLOW_UNISOLATED` | **Escape hatch.** `1` lets the server start when the isolation self-test fails. | Unset. See [the section below](#startup-self-test-agent-isolation-fail-closed) before you touch this. |
| `ASEC_LANDLOCK` | The worker filesystem policy: `enforce`, `required`, `off`. | `enforce`. `required` fails such an execution closed instead of degrading. |
| `ASEC_BROWSER_EXECUTABLE` | The Chromium binary to use. | Unset: the newest Chromium Playwright installed is used. |
| `ASEC_SHARED_BROWSER` | The shared browser with a live view and operator take-over. | Off — each agent run gets a private headless browser. |
| `ASEC_BROWSER_HEADED` | Run the shared browser headed instead of headless (needs a display on the host). | Off. |
| `ASEC_SHARED_BROWSER_LOCK_TIMEOUT` | How long an idle take-over keeps the shared browser before it expires. | `15m`. |
| `ASEC_SANDBOX` | `required` or `off`. | `required` in the shipped Compose file. With `required`, tasks are refused while the runner is unhealthy. |
| `ASEC_SANDBOX_INTERACTIVE_SHELL` | Interactive PTY sessions inside worker containers. | Off. |
| `ASEC_STATEFUL_GUARD` | The per-host stateful guard that keeps two workers off the same host. | On. |
| `ASEC_RUNNER_URL` | The runner endpoint. | `http://asec-runner:8789`. |
| `ASEC_RUNNER_TOKEN` | The shared secret between the console and the runner. | Required by the shipped Compose file. |
| `ASEC_RUNNER_BACKEND` | `docker` or `kubernetes`. | `docker`. |
| `ASEC_RUNNER_ADDR` | The runner's own listen address. | `:8789`. |
| `ASEC_WORKER_IMAGE` | The image the runner starts per task. | `asec-worker:local`. |
| `ASEC_WORKER_MEMORY_MIB` | The memory limit of a worker container. | `2048`; between `512` and `32768`. |
| `ASEC_WORKER_KVM`, `ASEC_WORKER_KVM_GID` | KVM device access for a worker. | Off. |
| `ASEC_WORKER_EXTRA_BINDS` | Extra operator bind mounts for every worker (`HOST:/mnt/extra/<subpath>[:ro]`). | |
| `ASEC_WORKER_EXTRA_BIND_ROOTS` | The absolute host roots an extra bind may sit under. | Empty refuses every extra bind. |
| `ASEC_WORKSPACE_ROOT`, `ASEC_AUDIT_ROOT`, `ASEC_KEYS_ROOT` | Paths inside the worker for the workspace, the audit log and the key directory. | `/app/data/tasks`, `/app/data/egress-audit`, `/app/keys`. |
| `ASEC_HOST_WORKSPACE_ROOT`, `ASEC_HOST_AUDIT_ROOT`, `ASEC_HOST_KEYS_ROOT` | The host-side paths of the same three, used by the runner to resolve the real source of a bind. | Derived from the data mount. |
| `ASEC_TASK_NET_PREFIX`, `ASEC_EGRESS_NET` | Network naming for per-task networks. | `asec-task-`, `egress-net`. |
| `ASEC_CAPTURE_UPSTREAM`, `ASEC_CAPTURE_NET`, `ASEC_CAPTURE_TOKEN` | The chained capture path between a task's egress proxy and the recording proxy. | `asec:8788`, `capture-net`. |
| `ASEC_EGRESS_LOG_PATH` | Where the egress proxy writes its audit log. | |
| `ASEC_EGRESS_PROXY` | A proxy URL for the platform's own outbound HTTP calls. `HTTP_PROXY`, `HTTPS_PROXY`, `http_proxy` and `https_proxy` have the same effect. | |
| `ASEC_EGRESS_PROXY_IMAGE` | The egress proxy image the runner starts. | `asec-egress-proxy:local`. |

### Kubernetes backend

Used when `ASEC_RUNNER_BACKEND=kubernetes`.

| Variable | Effect | Default |
|---|---|---|
| `ASEC_KUBE_NAMESPACE` | The namespace task pods run in. | The runner's own namespace. |
| `ASEC_KUBE_DATA_CLAIM` | The shared data volume claim. | Required in this mode. |
| `ASEC_KUBE_TASKS_SUBPATH` | Sub-path of the data claim for task workspaces. | `tasks`. |
| `ASEC_KUBE_AUDIT_SUBPATH` | Sub-path of the data claim for the audit log. | `egress-audit`. |
| `ASEC_KUBE_IMAGE_PULL_POLICY` | Pull policy for the task image. | `IfNotPresent`. |
| `ASEC_KUBE_RUNTIME_CLASS` | A `RuntimeClass` for task pods (`gvisor`, `kata`, …). | None. |
| `ASEC_KUBE_SERVICE_ACCOUNT` | The service account for task pods. Its token is never mounted. | |
| `ASEC_KUBE_PROXY_DENIED_CIDRS` | CIDRs added to the proxy's denied list. | |
| `ASEC_KUBE_CLUSTER_CIDRS` | Pod, service and node CIDRs that no scope may open. | |
| `ASEC_KUBE_DNS_NAMESPACE` / `ASEC_KUBE_DNS_LABELS` | Which DNS pods count as cluster DNS. | `kube-system`, `k8s-app=kube-dns`. |
| `ASEC_KUBE_POD_READY_TIMEOUT` | How long to wait for a task pod to become ready. | `2m`. |
| `ASEC_KUBE_PIN_NODE` | The node task pods must run on. | |
| `ASEC_KUBE_WORKER_CPU_LIMIT` / `ASEC_KUBE_WORKER_MEMORY_LIMIT` | Resource limits for a task pod. | `2` / `2Gi`. |

### Variables that are not `ASEC_`-prefixed but still matter

| Variable | Effect |
|---|---|
| `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB` | The database credentials used by the Compose file. |
| `EGRESS_MODE` | `enforce` turns on the egress-guard overlay. Anything else leaves outbound calls unrestricted, and the server logs a loud posture warning at startup. |
| `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, `OTEL_EXPORTER_OTLP_HEADERS`, `OTEL_RESOURCE_ATTRIBUTES`, `OTEL_SERVICE_NAME`, `OTEL_SDK_DISABLED` | OpenTelemetry trace export (OTLP/HTTP only). |
| `ASEC_URL`, `ASEC_TOKEN` | Used by `cmd/asec-mcp-server` to reach a running console — not by the server itself. |

---

## Startup self-test: agent isolation (fail-closed)

**This is the single most likely cause of a container that will not start.**

The console runs every agent-side process — the shell, custom tools, MCP stdio servers —
as an unprivileged executor: **uid 10001, gid 10001** by default, configured with
`-exec-uid` / `-exec-gid`. Before the stores open and before any agent runs, the server
proves the separation holds. The self-test launches a probe through the same shim the
agent's shell uses and checks, from inside that probe, that:

- the process runs as the executor and not as the server;
- it **cannot open the key directory** (`/app/keys`), `jwt.key` or `secret.key`;
- it cannot read the server's config file, the MITM CA private key or the traffic index;
- it cannot create an entry in the data, key, config or skill directories;
- it cannot reach the database without the server's password;
- the file tools cannot read the secrets either.

The check **fails closed**. A failed self-test stops the start with an error naming
every failure. The server does not limp on with a broken boundary.

### Why it fails in practice

The key directory must be **root-owned and mode `0700`**. A host bind mount is the usual
culprit: the image creates `/app/keys` with mode `0700`, but a bind mount over it takes
the host directory's mode, and a `0755` directory on the host is readable by the
executor. The server tightens the mode before the self-test runs, and fails the start
if it cannot.

**The volumes must live on the filesystem the Docker daemon runs on.** This is the most
likely cause of a failed start in practice, and it fails closed with an error like:

```
agent isolation self-test failed: the file tools opened /app/keys for reading …
```

That message means the executor could read the key directory — the boundary the
self-test exists to prove is not there. The usual reason is that `data/`, `keys/` and
`skills/` are bind-mounted from another machine's filesystem: a macOS host shared into
a Linux virtual machine through an idmapped `virtiofs` mount, for example. The
mount's ownership does not survive the crossing, so the executor appears to own the
host directory and can read what it should not.

Move the volumes onto the Docker host's own filesystem — a named volume, or a directory
on the VM's disk — and the self-test passes. Two overlays in this tree already do the
swap for you: `docker-compose.desktop.yml` replaces the three host bind mounts with
Docker-managed named volumes for Docker Desktop on Windows and macOS, and the
`docker-compose.orbstack.yml` overlay layers on top of it for OrbStack.

Two other causes of the same failure:

- The server is not running as root on Linux. The privilege drop then cannot be
  applied at all, the executor identity would be the server's own, the self-test
  reports exactly that, and the start is refused.
- The host platform cannot drop privileges at all. The self-test is unsupported
  there and fails by construction, and the start is refused the same way.
- The key directory was pointed at the base directory that holds the binary, which
  locks the executor out of the binary itself.

The check is fail-closed on every platform and in every privilege mode: there is no
"it is only a warning on a laptop" path.

### The escape hatch

`ASEC_ALLOW_UNISOLATED=1` (or the legacy flag `-dev-insecure-no-isolation`) starts the
server even when the self-test fails. **It disables the control.** In that mode agent
shells, custom tools, MCP servers and the file tools can read the server's keys, its
config and its database credentials, and can write to disk. A degraded start logs a
warning banner and reports `degraded` in `GET /api/health`. Use it on a development
host only; never on an instance that holds real credentials.

Fix the filesystem first: an isolated start needs the volumes on the Docker host's own
filesystem, and the escape hatch is a development-only way to work around a self-test
that is failing for some other reason.

---

## At-rest encryption and `secret.key`

Secrets held in the database — API keys, MCP server environment, task credentials,
proxy credentials and captured authentication headers — are sealed with AES-256-GCM
before they are written. The sealed value is stored as a JSON envelope whose key is
`__asec_enc`; each value gets its own nonce and is bound to its table and column with
additional authenticated data, so a ciphertext cannot be moved to another field. The
session cookie is `asec_token`; the JWT signing key is `jwt.key`.

**The encryption key is bound to the instance.** It is resolved in this order:

1. `ASEC_SECRET_KEY` (32 bytes, base64 or hex);
2. `<key dir>/secret.key` — `ASEC_JWT_KEY_DIR`, so `/app/keys/secret.key` in the image;
3. otherwise a new key is generated and written to `<key dir>/secret.key` with mode
   `0600`. An existing key file is never overwritten.

> **The trap:** a database restored **without** its matching `secret.key` cannot be
> opened. The server reads every sealed row at startup, and a key that cannot decrypt
> them fails the start with a secret-key error. It refuses to generate a fresh key
> over encrypted data, so the database cannot be silently orphaned. Back up the key
> directory with the database, and keep it under the same access controls — but outside
> the database dump.

The same applies to `jwt.key`: replacing it invalidates every session, and users must
sign in again.

---

## Build, run and verify locally

### Requirements

- Docker with Compose v2 (the supported path), **or** Go 1.26 and Node 22 for a source run.
- PostgreSQL is required; the console will not start without it.
- A model endpoint: `ANTHROPIC_API_KEY` or `OPENAI_API_KEY`, or a profile configured in
  the UI.

### With Docker Compose

```bash
git clone https://github.com/JoshSr-AI/aegis-secops-console.git
cd aegis-secops-console

# Set POSTGRES_PASSWORD, ASEC_RUNNER_TOKEN, and optionally a model key.
cp .env.example .env
$EDITOR .env

# Build the console and the runner, then the build-only sandbox images.
docker compose build asec asec-runner
docker compose --profile build-only build asec-worker asec-egress-proxy

# Start PostgreSQL, the console and the runner.
docker compose up -d
```

Open **http://localhost:8787**. The first visit to `/setup` asks for the one-time setup
token, which is printed to the server's console at startup:

```bash
docker compose logs asec | grep "Setup token"
```

Remove that line before you share startup logs or screenshots.

On Docker Desktop for Windows and macOS, add the Desktop overlay so the isolation
boundary holds — without it the console container crash-loops on the self-test:

```bash
docker compose -f docker-compose.yml -f docker-compose.desktop.yml up -d
```

### With the published image

```bash
docker compose -f docker-compose.ghcr.yml --profile build-only pull
docker compose -f docker-compose.ghcr.yml up -d
```

The published image is `ghcr.io/joshsr-ai/aegis-secops-console`. The Compose file pins an
explicit tag; an upgrade is an edit of `ASEC_IMAGE_TAG`, not an implicit pull of a moving
tag.

### Verify the deployment

```bash
# 1. The containers are up and the database is healthy.
docker compose ps

# 2. The console answers and reports its build.
curl -fsS http://127.0.0.1:8787/api/health | head -c 400; echo

# 3. The startup snapshot shows the effective configuration
#    (the DSN is redacted; no key or token value is ever logged).
docker compose logs asec | grep "\[config\] snapshot"

# 4. The isolation self-test passed.
docker compose logs asec | grep "\[isolation\] self-test passed"

# 5. The recording proxy is listening.
docker compose logs asec | grep "listening"
```

If step 4 prints nothing and the container is restarting, read
[the isolation section](#startup-self-test-agent-isolation-fail-closed) — it is the
expected cause. The snapshot line in step 3 also reports the key directory it used, the
DSN source and the noise profile, which is the fastest way to catch a mis-set variable.

### From source

```bash
# Backend only, on 127.0.0.1:8787.
go run ./cmd/asec

# Backend and UI, with the recording proxy on :8788.
./dev.sh

# Or, the UI on its own:
cd web && npm install && npm run dev     # :3000, /api proxied to the backend
```

The privilege drop needs root: the server applies it only when it runs as root, and
the startup is fail-closed. Run the source build as root, or set
`ASEC_ALLOW_UNISOLATED=1` on a throwaway development host. (The comment in `dev.sh`
still describes the older behaviour, where a non-root start degraded silently; the
current code refuses to start instead.)

### Build the binary yourself

```bash
./build.sh --target linux/amd64          # one target
./build.sh --release                      # the supported release matrix, packaged
```

`build.sh` honours `ASEC_BUILD_VERSION`, `ASEC_REVISION`, `ASEC_OUTPUT`,
`ASEC_SKIP_FRONTEND`, `ASEC_SKIP_NPM_CI` and `ASEC_COMPRESS`. The Docker build stage
calls the same script, so the image binary and a released binary come from one build
path.

### Run the checks

```bash
./scripts/verify.sh          # the CI checks locally
./scripts/verify.sh --full   # adds -race and the web static build
./scripts/verify.sh --go-only
```

---

## Operating an instance

### Health, logs and diagnostics

| Endpoint | What it gives you |
|---|---|
| `GET /api/health` | Liveness. Answered without a token; a caller with a valid session also gets the service name, the build version and the isolation mode (`isolated` or `degraded`). |
| `GET /api/ready` | Readiness. |
| `GET /api/stats` | Engine mode, whether a model is configured, and traffic counters. |
| `GET /api/logs`, `GET /api/logs/stream` | The live backend log sink; the UI shows it under **System → Logs**. The startup snapshot is there too. |
| `GET /api/logs/history` | Persisted log entries, oldest first. |

### Backup and restore

```bash
./scripts/backup.sh                        # database dump only, 14 rotations
./scripts/backup.sh --with-data --keep 30  # also archives the data/ bind mount
```

The dump runs inside the `postgres` service, so no host `psql` is needed. To restore
into an empty database:

```bash
gunzip -c backups/asec-db-<ts>.sql.gz | docker compose exec -T postgres \
  sh -c 'exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
```

Back up `/app/keys` (that is, `./keys` on the host) as well. Without `secret.key` the
restored database cannot be decrypted, and without `jwt.key` every session is invalid.

Schema migrations are forward-only. An older binary refuses to start against a database
that carries a migration it does not ship, so take a dump before upgrading.

### Rotating keys

```bash
./scripts/rotate-secrets.sh                      # key dir ./keys, DSN from the environment
./scripts/rotate-secrets.sh --key-dir /app/keys  # or point it at the key directory
```

The script stages the new keys, re-encrypts every sealed row, bumps the password
version and then moves the new keys into place with an atomic rename. Rotating
`secret.key` therefore invalidates active sessions as well; rotating `jwt.key`
invalidates every session. **Restart the console afterwards** so it loads the new
keys. Plan a short maintenance window.

### Upgrading

```bash
docker compose -f docker-compose.ghcr.yml pull
docker compose -f docker-compose.ghcr.yml up -d
```

Take a dump first. The Compose file pins an explicit image tag, so a pull only moves
what you asked it to move.

---

## Development

```
cmd/asec                process entry point
cmd/asec-mcp-server     MCP bridge: exposes a running console to external MCP clients
cmd/asec-runner         the sandbox runner
cmd/asec-exec-wrap      the per-execution wrapper
config/                 configuration resolution
db/                     persistence, schema and migrations
agent/                  LLM roles, tools, budgets
server/                 HTTP API, orchestration, approval gate
traffic/                the recording proxy
web/                    the Next.js frontend
extension/              the browser extension for capturing authenticated sessions
skills/                 reusable playbooks
docs/                   architecture, operations, sandbox, traffic and tooling notes
```

Useful documents in this tree:

| Document | What it covers |
|---|---|
| `docs/ARCHITECTURE.md` | The code-level map, the execution flow and the trust boundaries. |
| `docs/OPS.md` | Startup, configuration precedence, backup, key rotation, diagnostics. |
| `docs/SANDBOX.md` | The worker sandbox, the egress proxy and traffic capture of worker commands. |
| `docs/traffic-rewrite-rules.md` | The traffic rewrite engine. |
| `docs/LANDLOCK.md` | The worker filesystem policy. |
| `SECURITY.md` | The security policy: agent process isolation, trusted inputs, disclosure. |

---

## Responsible use

ASEC automates the mechanical parts of a security assessment. It can reach the systems
you point it at, with the credentials you give it, under the scope you declare.

- Only use it on systems you own or have explicit, written authorisation to assess.
- Keep the scope narrow and explicit; the scope model is the control that keeps an
  assessment inside its mandate.
- Treat the model endpoint and the traffic capture store as sensitive: both hold
  material that an attacker would want.
- `SECURITY.md` describes the trusted-input and scope enforcement in detail, and how to
  report a problem in the product itself.

---

## Licence and lineage

ASEC is distributed under the **GNU Affero General Public License, version 3**. The
`LICENSE` file is the licence text, unchanged.

This is a **modified version** of an earlier AGPL-3.0 project. The complete lineage
record — the upstream project, the upstream repository, the exact commit this tree is
based on, every sanitisation rule that was applied, the branch model, and the
determinism proof for the rewrite — is in **[UPSTREAM.md](UPSTREAM.md)**.

Per the AGPL, the modification record is kept in the commit history and in the
sanitiser tooling that produced this tree.
