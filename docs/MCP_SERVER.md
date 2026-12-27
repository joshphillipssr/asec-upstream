# ASEC MCP Stdio Server (`asec-mcp-server`)

`cmd/asec-mcp-server` exposes a running ASEC instance over the Model Context Protocol (MCP) JSON-RPC 2.0 stdio transport so external MCP clients and IDEs can inspect companies, tasks, coverage, findings, egress posture, and reports, or start tasks and finding retests via ASEC's authenticated HTTP API.

## Build

```bash
go build -trimpath -o asec-mcp-server ./cmd/asec-mcp-server
```

## Configuration

| Environment variable | Required | Description |
| --- | --- | --- |
| `ASEC_URL` | Yes | Base `http://` or `https://` URL of the ASEC server (for example `http://127.0.0.1:8787`). Credentials embedded in the URL are rejected. |
| `ASEC_TOKEN` | Recommended | Operator Bearer JWT sent in `Authorization: Bearer <token>`. Never logged or echoed in errors. |

## Security Boundaries

- **No approval-decision tools and Turbo off by default**: `asec-mcp-server` does not expose target-gate or command-intercept decision endpoints. `asec_create_task` explicitly sends `"turbo": false` unless the caller passes `turbo: true`, so target-gate prompts, command intercepts, and agent-discovered scope additions stay pending for an operator in the Web UI by default. Linking `company_ids` through the operator-authenticated `POST /api/tasks` API enables `target_gate` and records the operator-linked company scope; passing `turbo: true` opts in to Turbo auto-acceptance for non-`HumanOnly` approval requests and auto-promotion of in-scope agent-discovered scope additions.
- **No redirect following**: HTTP redirects are refused so Bearer tokens cannot leak to another origin.
- **Strict argument validation**: `task_id`, `finding_id`, `company_id`, and each entry in `company_ids` (at most 32 unique IDs) must be positive integers before constructing API requests; `asec_list_companies`, `asec_list_tasks`, `asec_create_task`, `asec_list_finding_retests`, `asec_list_active_retests`, and `asec_set_finding_status` require a JSON object, enforce exact case-sensitive field names without duplicates, and reject unknown arguments and trailing JSON before sending a request (`asec_set_finding_status` also validates `status` against the exact server triage enum).
- **Bounded payloads**: JSON-RPC input lines are capped at 1 MiB and HTTP responses at 512 KiB (`asec_list_companies`, `asec_list_finding_retests`, and `asec_list_active_retests` return `isError: true` if a response exceeds 512 KiB rather than returning truncated JSON).

## Available Tools

- Read-only: `asec_health`, `asec_list_companies`, `asec_list_tasks` (optional `company_id` filter), `asec_get_task`, `asec_list_findings`, `asec_get_task_coverage`, `asec_get_task_frontier`, `asec_get_task_egress`, `asec_get_task_report`, `asec_list_finding_retests`, `asec_list_active_retests`
- Operator actions: `asec_create_task` (supports optional `company_ids` and `turbo`, defaulting to `turbo: false`), `asec_start_finding_retest`, `asec_set_finding_status`

### Finding Retests (`asec_list_finding_retests`, `asec_list_active_retests`)

- `asec_list_finding_retests` calls `GET /api/exploration/findings/{id}/retests` and returns `{"retests": [...]}` ordered newest first (`id DESC`), including `id`, `finding_id` (JSON integer), `conversation_id`, `status`, `verdict`, `notes`, `summary`, `evidence`, `error`, `created_at`, `started_at`, and `finished_at`. Internal agent `snapshot` payloads are omitted by the server, an unknown `finding_id` returns `HTTP 404`, and a response exceeding the 512 KiB cap returns `isError: true`.
- `asec_list_active_retests` calls `GET /api/exploration/findings/retests/active` and returns `{"retests": [...]}` for all `pending` or `running` finding retests with an associated `conversation_id` across all findings (all tasks as well as standalone/detached findings), ordered ascending by retest ID, with compact status fields (`id`, `finding_id` as a JSON string matching `/api/exploration/findings`, `conversation_id`, `status`). It takes no arguments (omitted `arguments` are normalized to `{}`); explicit non-object values (including `null`) and unexpected fields (such as `task_id` or `finding_id`) are rejected client-side instead of being silently ignored, and a response exceeding the 512 KiB cap returns `isError: true`.

### Finding Triage (`asec_set_finding_status`)

`asec_set_finding_status` calls `PATCH /api/exploration/findings/{id}` with `{"status": "<value>"}` using the operator Bearer token. Accepted values match ASEC's triage states (`pending`, `in_progress`, `confirmed`, `resolved`, `fixed`, `false_positive`, `ignored`, `duplicate`, `risk_accepted`).

The server updates the standalone finding row and mirrors the status onto the originating exploration node (when present) in one transaction; an unknown `finding_id` returns `HTTP 404`. It also attempts to register a status-change notification in that transaction on a best-effort basis; if notification registration fails, the status update still commits and resubmitting the same status does not register the event again. Triage states `false_positive`, `duplicate`, and `ignored` exclude the finding from generated task reports (`asec_get_task_report`) and reopen any task goal proved solely by that finding; `fixed` and `risk_accepted` keep the finding counted as a valid finding in task reports and goal proof. Explicit non-object values (including `null`), duplicate or case-variant field names, trailing JSON, and unknown fields (for example `note`) are rejected client-side instead of being silently ignored.
