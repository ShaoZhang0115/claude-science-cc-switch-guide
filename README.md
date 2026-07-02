# Claude Science via cc-switch

[English](README.md) | [简体中文](README.zh-CN.md)

This repository documents and automates a practical Claude Science integration path through cc-switch. The goal is to make Claude Science use a third-party Anthropic-compatible provider as its main model, while keeping real provider credentials inside cc-switch.

Supported baseline: cc-switch PR [farion1231/cc-switch#4846](https://github.com/farion1231/cc-switch/pull/4846), or any later cc-switch version with equivalent Claude Science support.

## Summary

Claude Science main-model requests use the Anthropic `/v1/messages` shape. The integration should proxy the main model path, not `managed_endpoints`. `managed_endpoints` is for Science tool-side model routing and does not replace the Claude Science main brain.

The supported path is:

1. Run the cc-switch local proxy, currently `http://127.0.0.1:15721`.
2. Create an isolated Claude Science managed profile at `~/.cc-switch/claude-science-proxy`.
3. Write a local proxy-managed OAuth token that Claude Science accepts as a logged-in profile.
4. Start Claude Science with `ANTHROPIC_BASE_URL=http://127.0.0.1:15721`.
5. Let Claude Science GUI send `/v1/messages` to cc-switch, then let cc-switch forward to the selected third-party provider.

```mermaid
flowchart LR
  A["Claude Science GUI"] --> B["Claude Science daemon"]
  B --> C["ANTHROPIC_BASE_URL=http://127.0.0.1:15721"]
  C --> D["cc-switch proxy"]
  D --> E["Selected cc-switch provider"]
  E --> F["Third-party Anthropic-compatible API"]
```

## One-Command Launch

If your cc-switch provider is already configured, the fastest path is:

```bash
cp config/example.env .env
$EDITOR .env
./scripts/launch-science.sh
```

At minimum, `.env` should contain `CC_SWITCH_REPO` when the cc-switch proxy is not already running:

```text
CC_SWITCH_REPO=/absolute/path/to/cc-switch
CC_SWITCH_PROXY_URL=http://127.0.0.1:15721
```

The launcher will:

1. Create or refresh the managed profile at `~/.cc-switch/claude-science-proxy`.
2. Write a Claude Science-compatible encrypted proxy OAuth token.
3. Start cc-switch with `pnpm dev` if `127.0.0.1:15721` is not listening and `CC_SWITCH_REPO` is set.
4. Optionally start the local Science shim when `SCIENCE_SHIM_MODE` requires it.
5. Start Claude Science with the selected proxy URL.
6. Open the Claude Science URL.

Start without opening the browser:

```bash
./scripts/launch-science.sh --no-open
```

Require an existing cc-switch proxy instead of auto-starting one:

```bash
./scripts/launch-science.sh --no-start-cc-switch
```

Force the DeepSeek compatibility shim for an older cc-switch build:

```bash
SCIENCE_SHIM_MODE=always ./scripts/launch-science.sh
```

If the launcher started cc-switch dev, stop it with:

```bash
./scripts/stop-cc-switch-dev.sh
```

## Required Configuration

You only need three things:

1. Install the Claude Science CLI.
   - Default path: `~/.claude-science/bin/claude-science`
   - Override path: `CLAUDE_SCIENCE_BIN=/path/to/claude-science`

2. Configure a working Claude provider in cc-switch.
   - Example base URL: `https://api.deepseek.com/anthropic`
   - Store the API key or auth token in the cc-switch provider configuration.
   - Do not put real third-party keys into Claude Science.

3. Start Claude Science through cc-switch or this repository.
   - Use the cc-switch Claude Science launcher, or run `./scripts/launch-science.sh`.
   - You do not need to modify the default `~/.claude-science` profile.
   - You do not need to configure Claude Science `managed_endpoints`.

## Managed Profile

cc-switch or the launcher manages these files:

```text
~/.cc-switch/claude-science-proxy/
  config.toml
  encryption.key
  .oauth-tokens/local-dev.enc
  operon-cli.db
  logs/
```

Claude Science is started with:

```text
ANTHROPIC_BASE_URL=http://127.0.0.1:15721
ANTHROPIC_AUTH_TOKEN=PROXY_MANAGED
ANTHROPIC_API_KEY=PROXY_MANAGED
```

`PROXY_MANAGED` is not a real upstream credential. It is only a local placeholder that lets the isolated Claude Science profile pass its login checks. Real third-party provider credentials stay in cc-switch.

## DeepSeek Compatibility

Claude Science can emit request shapes that DeepSeek's Anthropic-compatible endpoint rejects. The cc-switch PR handles the known cases:

- `thinking.type = "auto"` becomes `thinking.type = "adaptive"`.
- Valid `tool_choice` requests keep `tool_choice`, while top-level thinking is disabled and effort fields are removed.
- Reactive retry removes thinking beta headers when the upstream returns a thinking/tool-choice incompatibility.

The typical error fixed by this layer is:

```text
Thinking mode does not support this tool_choice
```

If your local cc-switch build does not yet include those request rewrites, run
the launcher with the lightweight local shim enabled:

```bash
SCIENCE_SHIM_MODE=always ./scripts/launch-science.sh
```

The launcher will start or verify the cc-switch target first, then start the
shim and point Claude Science at it:

```text
Claude Science -> 127.0.0.1:15722 science-shim -> 127.0.0.1:15721 cc-switch
```

You can also run the shim manually:

```bash
./scripts/start-science-shim.sh
./scripts/launch-science.sh --proxy-url http://127.0.0.1:15722
```

The shim only rewrites the DeepSeek-incompatible thinking fields. Stop a
manually started shim with:

```bash
./scripts/stop-science-shim.sh
```

Shim modes:

- `never`: do not use the shim. This is the default and is correct for cc-switch builds with native Claude Science rewrites.
- `always`: start the shim and point Claude Science at `SCIENCE_SHIM_URL`.
- `auto`: use the shim when the launcher can tell from `CC_SWITCH_REPO` that native rewrites are absent, or when `CC_SWITCH_PROXY_URL` already points at the shim listener.

## Validation

Run a read-only diagnostic first:

```bash
./scripts/doctor.sh
```

Use strict mode if missing requirements should return a non-zero exit code:

```bash
./scripts/doctor.sh --strict
```

In the Claude Science GUI, run a real tool task:

```text
Use Python to create two artifacts named cc_switch_manual_smoke.csv and cc_switch_manual_smoke.md.
The CSV should contain alpha=17, beta=23, gamma=42, total=82.
The markdown must include MANUAL_SCIENCE_PROXY_OK.
In the final answer include MANUAL_SCIENCE_PROXY_OK and both artifact filenames.
```

Then check artifacts:

```bash
./scripts/query-artifacts.sh 'cc_switch_manual_smoke%'
```

Check whether the DeepSeek thinking/tool-choice error count increased:

```bash
./scripts/count-toolchoice-errors.sh
```

If the count stays stable across a new GUI tool task, the compatibility layer is not triggering the Science dependency-extraction failure again.

## Verified Local Result

Local validation used:

- cc-switch proxy: `127.0.0.1:15721`
- Claude Science GUI: `http://localhost:55263/projects/proj_3e15ad38b187/frames/61137dc0-03f3-4576-836b-175b263918ca`
- provider: DeepSeek official Anthropic-compatible endpoint
- GUI marker: `TOOLCHOICE_REGRESSION6_OK`
- artifacts:
  - `cc_switch_toolchoice_regression6_20260701.csv`
  - `cc_switch_toolchoice_regression6_20260701.md`
- `Thinking mode does not support this tool_choice` count: 11 before the GUI run, still 11 after the GUI run

## FAQ

### Science logs a 401 profile fetch

With the managed profile identity `cc-switch-proxy@local.invalid` / `PROXY_MANAGED`, Claude Science may log a Claude.ai profile fetch 401. This is not a main-model proxy failure if the GUI runs, `/v1/messages` reaches cc-switch, tools complete, and artifacts are saved.

### The GUI says python, r, or operon-mcp environments failed

This usually comes from Science environment or MCP catalog initialization. Python tools may still work. Treat a real Python tool run and saved artifacts as the source of truth.

### Where are cc-switch logs?

Use:

```text
~/.cc-switch/logs/cc-switch.log
```

Useful search terms:

```text
/v1/messages
https://api.deepseek.com/anthropic/v1/messages
RECT-001
Thinking mode does not support this tool_choice
```

### Where are Claude Science logs?

Use today's managed profile log:

```text
~/.cc-switch/claude-science-proxy/logs/server-YYYYMMDD.log
```

Useful search terms:

```text
[AgentService] Completed
[artifacts] saved
dependency-extraction
Thinking mode does not support this tool_choice
```

## Scripts

- `scripts/launch-science.sh`: create the managed profile, start cc-switch if needed, and launch Claude Science.
- `scripts/doctor.sh`: read-only diagnostic for CLI, managed profile, proxy port, Science status, logs, and DB.
- `scripts/start-science-shim.sh`: start a local DeepSeek compatibility shim on `127.0.0.1:15722`.
- `scripts/stop-science-shim.sh`: stop the local DeepSeek compatibility shim.
- `scripts/stop-cc-switch-dev.sh`: stop the cc-switch dev process started by `launch-science.sh`.
- `scripts/count-toolchoice-errors.sh`: count DeepSeek thinking/tool-choice errors in Science logs.
- `scripts/query-artifacts.sh`: inspect artifact records in the managed profile DB.

`launch-science.sh` writes profile files only under the managed profile. The
shim start/stop scripts write their pid/log files under that profile and use
`launchctl` to manage the local shim process. They do not read, print, or save
real third-party API keys.
