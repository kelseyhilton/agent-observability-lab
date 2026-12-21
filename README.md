# Adjust Accordingly //> Agent Observability Lab

Collect telemetry (metrics, logs and traces) from Codex CLI, Claude Code or GitHub Copilot CLI using a local Grafana monitoring stack. Explore token consumption, resource usage, tool calls and permission decisions.

## Before you start

- [Docker Desktop](https://docs.docker.com/get-docker/) (Linux containers) or Docker Engine 28+.
- At least one installed, signed-in CLI: [Codex](https://developers.openai.com/codex/cli/), [Claude Code](https://code.claude.com/docs/en/setup) or [GitHub Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/install-copilot-cli).
- Git and an empty or disposable test repository with synthetic data for each agent. To create one, make a new folder outside the lab folder, open a terminal there, and run `git init`.

**Privacy:** This is a development lab, not an offline environment. Agent model requests and normal vendor telemetry still go to their providers. The additional telemetry is stored locally and can contain sensitive metadata even with content capture restricted. Use synthetic data, keep files out of shared/synced folders and keep ports bound to localhost. Reporting and retention settings in `lgtm.env` reduce exposure but do not guarantee no outbound traffic; strict isolation requires an approved network policy verified separately.

## 1. Start Grafana

Extract this ZIP. Start Docker and open PowerShell (Windows) or a terminal (Mac/Linux) in the `Agent-Observability-Lab` folder, where you will find `lgtm.env`. Run:

```sh
docker run hello-world
```

If Docker is running correctly, start the Grafana monitoring container. The commands assume `aa-lgtm` and `aa-agent-observability-data` are new or belong to this lab; if not, choose new names consistently:

```sh
docker run -d --name aa-lgtm --env-file lgtm.env -p 127.0.0.1:3000:3000 -p 127.0.0.1:4318:4318 -v aa-agent-observability-data:/data grafana/otel-lgtm:0.44.0
```

Here's what the command does:

- `-p 127.0.0.1:3000:3000` exposes Grafana on your computer only.
- `-p 127.0.0.1:4318:4318` exposes the OpenTelemetry HTTP receiver.
- `-v aa-agent-observability-data:/data` keeps dashboard settings and telemetry in a named Docker volume, even if we replace the container.
- `--env-file lgtm.env` loads the local lab privacy and retention settings. Open that file to see the settings.

Check that the container is running with `docker ps`. Open <http://127.0.0.1:3000>, sign in with `admin` / `admin` on first use, and change the password. Nothing has sent telemetry yet.

If Docker fails to start, wait for Docker Desktop's engine to be ready. For a port or container-name conflict, check `docker ps -a`; do not remove another project's resources. For startup errors, run `docker logs aa-lgtm`.

## 2. Connect Codex and Claude Code

Choose the CLI(s) you use. If you only use Copilot, skip to Step 3. Back up settings, merge rather than replace them, and verify inherited exporter endpoints, headers, protocol and certificate overrides and managed policy before use.

### Codex CLI

These user-level settings can collect data from other repositories too. Restore them before using Codex for work outside the experiment. Open `~/.codex/config.toml` (Mac/Linux) or `%USERPROFILE%\.codex\config.toml` (Windows). Add or merge the following, then launch `codex` in your test repository.

```toml
[otel]
environment = "sandbox"
log_user_prompt = false
log_agent_responses = false
log_guardian_assessments = false

[otel.tool_result]
max_bytes = 0

[otel.exporter.otlp-http]
endpoint = "http://127.0.0.1:4318/v1/logs"
protocol = "binary"

[otel.metrics_exporter.otlp-http]
endpoint = "http://127.0.0.1:4318/v1/metrics"
protocol = "binary"

[otel.trace_exporter.otlp-http]
endpoint = "http://127.0.0.1:4318/v1/traces"
protocol = "binary"
```

[Codex configuration reference](https://developers.openai.com/codex/config-reference).

### Claude Code

In your test repository, open or create `.claude/settings.local.json` and add it to `.gitignore`. Merge the following into the existing `env` object, or use it as the whole file if there are no existing settings. Save and launch `claude` from that repository. Organization-managed settings may take precedence.

```json
{
  "env": {
    "CLAUDE_CODE_ENABLE_TELEMETRY": "1",
    "OTEL_METRICS_EXPORTER": "otlp",
    "OTEL_LOGS_EXPORTER": "otlp",
    "OTEL_EXPORTER_OTLP_PROTOCOL": "http/protobuf",
    "OTEL_EXPORTER_OTLP_ENDPOINT": "http://127.0.0.1:4318",
    "OTEL_EXPORTER_OTLP_METRICS_PROTOCOL": "http/protobuf",
    "OTEL_EXPORTER_OTLP_LOGS_PROTOCOL": "http/protobuf",
    "OTEL_EXPORTER_OTLP_METRICS_ENDPOINT": "http://127.0.0.1:4318/v1/metrics",
    "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT": "http://127.0.0.1:4318/v1/logs",
    "OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE": "cumulative",
    "OTEL_METRIC_EXPORT_INTERVAL": "10000",
    "OTEL_LOG_USER_PROMPTS": "0",
    "OTEL_LOG_ASSISTANT_RESPONSES": "0",
    "OTEL_LOG_TOOL_DETAILS": "0",
    "OTEL_LOG_TOOL_CONTENT": "0",
    "OTEL_LOG_RAW_API_BODIES": "0"
  }
}
```

The ten-second interval helps with testing. [Claude Code monitoring guide](https://code.claude.com/docs/en/monitoring-usage).

Try asking each configured agent to list the files in your disposable repository. Exit normally to flush telemetry. In Grafana, check **Explore** or **Drilldown** for metrics and log events; Codex can also export traces.

## 3. Add HTTPS for GitHub Copilot CLI (optional)

If you don't use Copilot, skip to Step 4. Copilot's OTLP HTTP exporter requires HTTPS, even for localhost. We need a certificate and an additional receiver on port 4319. Codex and Claude Code will continue to use port 4318.

### A. Generate a local certificate

From the lab folder, run this Docker command. It starts a temporary Alpine Linux container to run the included OpenSSL certificate script:

```sh
docker run --rm --mount "type=bind,source=${PWD}/generate-certs.sh,target=/lab/generate-certs.sh,readonly" --mount "type=bind,source=${PWD}/certs,target=/certs" alpine:3.22 sh /lab/generate-certs.sh
```

Look in `certs` for `root.crt`, `server.crt` and `server.key`. The public CA certificate (`root.crt`) is what Copilot will trust; the server certificate and private key are for the Collector. They are valid for 14 days. Keep the key private. No system-wide trust change is needed.

### B. Add a secure receiver to the Collector

Open `tls-receiver.yaml`. This adds an HTTPS listener on port 4319 and sends its telemetry through the same logs, metrics and traces pipelines as the initial HTTP listener.

Exit any running agents. Stop and remove only the Grafana container you created in Step 1. Its named volume will retain your data.

```sh
docker stop aa-lgtm
docker rm aa-lgtm
```

Start Grafana again, adding the new port, certificate mount and Collector configuration:

```sh
docker run -d --name aa-lgtm --env-file lgtm.env -p 127.0.0.1:3000:3000 -p 127.0.0.1:4318:4318 -v aa-agent-observability-data:/data -p 127.0.0.1:4319:4319 --mount "type=bind,source=${PWD}/tls-receiver.yaml,target=/lab/tls-receiver.yaml,readonly" --mount "type=bind,source=${PWD}/certs,target=/certs,readonly" grafana/otel-lgtm:0.44.0 --otelcol-config=file:/lab/tls-receiver.yaml
```

Run `docker ps` and confirm that all three ports bind to 127.0.0.1. Reopen Grafana; the dashboard and data volume are the same.

### C. Test the HTTPS receiver

From the lab folder, run the command for your operating system.

PowerShell:
```powershell
curl.exe -i --ssl-revoke-best-effort --cacert .\certs\root.crt -H "Content-Type: application/json" -d '{}' https://127.0.0.1:4319/v1/traces
```

Mac/Linux:
```sh
curl -i --cacert ./certs/root.crt -H 'Content-Type: application/json' -d '{}' https://127.0.0.1:4319/v1/traces
```

Expect HTTP 200. This is an empty test request, not a real trace. The Windows revocation option handles unavailable revocation information for this local test only; it still checks trust and server identity. If verification fails, check the certificate files and `docker logs aa-lgtm`. Do not use `--insecure`. To renew expired certificates, stop the lab, move the three old files aside, rerun Step 3A and start the container again with `docker start aa-lgtm`; delete retired private keys.

### D. Configure Copilot

Use the HTTPS endpoint (port 4319). Run the commands below in a dedicated terminal initially opened in the extracted lab folder. After setting the absolute certificate path, change to your disposable repository before launching Copilot.

PowerShell:
```powershell
$env:COPILOT_OTEL_ENABLED = "true"
$env:COPILOT_OTEL_EXPORTER_TYPE = "otlp-http"
Remove-Item Env:COPILOT_OTEL_FILE_EXPORTER_PATH -ErrorAction SilentlyContinue
$env:OTEL_EXPORTER_OTLP_ENDPOINT = "https://127.0.0.1:4319"
Remove-Item Env:OTEL_EXPORTER_OTLP_TRACES_ENDPOINT, Env:OTEL_EXPORTER_OTLP_METRICS_ENDPOINT, Env:OTEL_EXPORTER_OTLP_LOGS_ENDPOINT -ErrorAction SilentlyContinue
$env:OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
$env:OTEL_EXPORTER_OTLP_CERTIFICATE = (Resolve-Path .\certs\root.crt).Path
$env:OTEL_INSTRUMENTATION_GENAI_CAPTURE_CONTENT = "NO_CONTENT"
$env:OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT = "false"
```

Mac/Linux:
```sh
export COPILOT_OTEL_ENABLED=true
export COPILOT_OTEL_EXPORTER_TYPE=otlp-http
unset COPILOT_OTEL_FILE_EXPORTER_PATH
export OTEL_EXPORTER_OTLP_ENDPOINT=https://127.0.0.1:4319
unset OTEL_EXPORTER_OTLP_TRACES_ENDPOINT OTEL_EXPORTER_OTLP_METRICS_ENDPOINT OTEL_EXPORTER_OTLP_LOGS_ENDPOINT
export OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
export OTEL_EXPORTER_OTLP_CERTIFICATE="$(pwd)/certs/root.crt"
export OTEL_INSTRUMENTATION_GENAI_CAPTURE_CONTENT=NO_CONTENT
export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT=false
```

Change to your test repository in this terminal and run `copilot`. Repeat the environment block for each new Copilot terminal. Do not reuse this terminal for the other agents. [Copilot telemetry reference](https://docs.github.com/en/copilot/reference/enterprise-administrators/opentelemetry-reference).

## 4. Send some test data

In a separate disposable repository for each agent, give it these prompts:

1. List the files and run `git status`.
2. Create `sandbox-test.txt` with the text "Hello World". Add a second line, then rename the file to `sandbox-renamed.txt`.
3. Stage that file without committing. Then ask the agent to delete the disposable file.

If an approval prompt appears, try one approval and one denial. Don't loosen permission settings to force a prompt; skip dependent actions if denied.

Exit each CLI normally to let telemetry flush. In Grafana, open **Drilldown** or **Explore** and check metrics (Prometheus), log events (Loki, Codex/Claude) and traces (Tempo, Codex/Copilot). Allow time for export and use a recent time range. If no data appears, confirm the agent's exporter destination, restart the CLI, recheck HTTPS for Copilot and inspect `docker logs aa-lgtm`. In Explore use the metric, label or service browser to find the signals actually available.

## 5. Design your own dashboard

Start with a question you want answered, then browse the [Grafana dashboard catalog](https://grafana.com/grafana/dashboards/) or build your own. You can use the following prompt to help get you started with AI.

> I use [agent names and versions] with local Grafana, Prometheus, Loki and Tempo. I want to measure [question]. Help me discover the signals available in Grafana Explore and build one panel at a time. Use current official documentation. Ask only for redacted metric and field names, give me a query and panel settings, and explain how to verify them. Don't invent metrics or confuse missing data with zero. Explain any limitations.

Test each query in Explore with a known task. Token categories differ by agent, sampled counters can miss short sessions, estimated API costs are not subscription bills and Copilot AI units are not dollars. Permission-policy decisions are not necessarily human approvals. Judge efficiency alongside output quality, time and rework.

## 6. Stop or start fresh

Exit the CLIs, restore any modified settings and close the Copilot terminal. From the lab folder:

```sh
docker stop aa-lgtm
```

Use `docker start aa-lgtm` to resume with your data intact. To reset or remove the lab, export any dashboard JSON you want to keep first, then run:

```sh
docker stop aa-lgtm
docker rm aa-lgtm
docker volume rm aa-agent-observability-data
```

**This deletes the lab's stored telemetry, dashboards and Grafana settings.** To start fresh, rerun the `docker run` command from Step 1 (HTTP only) or Step 3B (HTTP and HTTPS, after confirming certificates are valid). Change the default password again and import the saved dashboard JSON. Existing valid certificates remain; delete the three generated files in `certs` separately when finished. This does not erase agent histories, provider records, exports or backups.
