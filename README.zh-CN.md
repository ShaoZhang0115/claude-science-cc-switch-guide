# Claude Science via cc-switch

[English](README.md) | [简体中文](README.zh-CN.md)

本仓库记录并自动化 Claude Science 通过 cc-switch 接入第三方模型的实践路径。目标是让 Claude Science 使用第三方 Anthropic-compatible provider 作为主模型，同时真实 provider 凭据仍然只保存在 cc-switch 中。

适用基线：cc-switch PR [farion1231/cc-switch#4846](https://github.com/farion1231/cc-switch/pull/4846)，或包含同等 Claude Science 支持的后续版本。

## 核心结论

Claude Science 的主模型请求会走 Anthropic `/v1/messages` 形态。兼容方案应该代理主模型链路，而不是优先走 `managed_endpoints`。`managed_endpoints` 解决的是 Science 工具侧模型路由，不是替换 Claude Science 主脑。

支持路径是：

1. 启动 cc-switch 本地代理，目前默认 `http://127.0.0.1:15721`。
2. 创建隔离的 Claude Science managed profile：`~/.cc-switch/claude-science-proxy`。
3. 写入 Claude Science 认可的本地 proxy-managed OAuth token，让 Science 处于已登录 profile 状态。
4. 用 `ANTHROPIC_BASE_URL=http://127.0.0.1:15721` 启动 Claude Science。
5. Claude Science GUI 的 `/v1/messages` 请求进入 cc-switch，再由 cc-switch 转给当前选中的第三方 provider。

```mermaid
flowchart LR
  A["Claude Science GUI"] --> B["Claude Science daemon"]
  B --> C["ANTHROPIC_BASE_URL=http://127.0.0.1:15721"]
  C --> D["cc-switch proxy"]
  D --> E["Selected cc-switch provider"]
  E --> F["Third-party Anthropic-compatible API"]
```

## 一键启动

如果 cc-switch provider 已经配置好，最快路径是：

```bash
cp config/example.env .env
$EDITOR .env
./scripts/launch-science.sh
```

当 cc-switch proxy 尚未运行时，`.env` 至少需要提供：

```text
CC_SWITCH_REPO=/absolute/path/to/cc-switch
CC_SWITCH_PROXY_URL=http://127.0.0.1:15721
```

脚本会自动做这些事：

1. 生成或刷新 `~/.cc-switch/claude-science-proxy` managed profile。
2. 写入 Claude Science 认可的 encrypted proxy OAuth token。
3. 如果 `127.0.0.1:15721` 没有监听，并且设置了 `CC_SWITCH_REPO`，自动执行 `pnpm dev` 启动 cc-switch。
4. 在 `SCIENCE_SHIM_MODE` 需要时自动启动本地 Science shim。
5. 用选定的 proxy URL 启动 Claude Science。
6. 打开 Claude Science URL。

不想自动打开浏览器：

```bash
./scripts/launch-science.sh --no-open
```

不想自动启动 cc-switch，只检查现有 proxy：

```bash
./scripts/launch-science.sh --no-start-cc-switch
```

旧版 cc-switch 需要强制启用 DeepSeek 兼容 shim：

```bash
SCIENCE_SHIM_MODE=always ./scripts/launch-science.sh
```

如果脚本自动启动了 cc-switch dev，可用下面命令停止：

```bash
./scripts/stop-cc-switch-dev.sh
```

## 需要配置什么

只需要三件事：

1. 安装 Claude Science CLI。
   - 默认路径：`~/.claude-science/bin/claude-science`
   - 自定义路径：`CLAUDE_SCIENCE_BIN=/path/to/claude-science`

2. 在 cc-switch 里配置一个可用 Claude provider。
   - base URL 示例：`https://api.deepseek.com/anthropic`
   - API key 或 auth token 放在 cc-switch provider 配置里。
   - 不要把真实第三方 key 写进 Claude Science。

3. 通过 cc-switch 或本仓库脚本启动 Claude Science。
   - 使用 cc-switch UI 的 Claude Science 启动入口，或运行 `./scripts/launch-science.sh`。
   - 不需要手动改默认的 `~/.claude-science` profile。
   - 不需要配置 Claude Science `managed_endpoints`。

## Managed Profile

cc-switch 或本仓库脚本会管理下面这些文件：

```text
~/.cc-switch/claude-science-proxy/
  config.toml
  encryption.key
  .oauth-tokens/local-dev.enc
  operon-cli.db
  logs/
```

Claude Science 启动时注入：

```text
ANTHROPIC_BASE_URL=http://127.0.0.1:15721
ANTHROPIC_AUTH_TOKEN=PROXY_MANAGED
ANTHROPIC_API_KEY=PROXY_MANAGED
```

`PROXY_MANAGED` 不是真实上游凭据，只是让隔离的 Claude Science profile 通过登录状态检查的本地占位值。真实第三方模型凭据仍然只保存在 cc-switch provider 中。

## DeepSeek 兼容点

Claude Science 会触发一些 DeepSeek Anthropic-compatible endpoint 不接受的请求形态。cc-switch PR 已处理已知情况：

- `thinking.type = "auto"` 会改成 `thinking.type = "adaptive"`。
- 有效 `tool_choice` 请求会保留 `tool_choice`，同时禁用 top-level thinking 并移除 effort 字段。
- reactive retry 遇到 thinking/tool-choice 不兼容错误时，会移除 thinking beta header。

这解决的典型错误是：

```text
Thinking mode does not support this tool_choice
```

如果你的本地 cc-switch 版本还没有包含这些 request rewrite，可以在启动
Claude Science 时启用轻量本地 shim：

```bash
SCIENCE_SHIM_MODE=always ./scripts/launch-science.sh
```

launcher 会先启动或确认 cc-switch target，再启动 shim，并让 Claude
Science 连接 shim：

```text
Claude Science -> 127.0.0.1:15722 science-shim -> 127.0.0.1:15721 cc-switch
```

也可以手动启动 shim：

```bash
./scripts/start-science-shim.sh
./scripts/launch-science.sh --proxy-url http://127.0.0.1:15722
```

shim 只改写 DeepSeek 不兼容的 thinking 字段。停止手动启动的 shim：

```bash
./scripts/stop-science-shim.sh
```

shim 模式：

- `never`：不使用 shim。默认值，适合已经内置 Claude Science rewrite 的 cc-switch。
- `always`：启动 shim，并让 Claude Science 连接 `SCIENCE_SHIM_URL`。
- `auto`：当 launcher 能从 `CC_SWITCH_REPO` 判断 native rewrite 缺失，或 `CC_SWITCH_PROXY_URL` 已经指向 shim listener 时启用 shim。

## 验证流程

先运行只读诊断：

```bash
./scripts/doctor.sh
```

如果希望缺项时返回非 0，用严格模式：

```bash
./scripts/doctor.sh --strict
```

在 Claude Science GUI 中发送一个真实工具任务，例如：

```text
Use Python to create two artifacts named cc_switch_manual_smoke.csv and cc_switch_manual_smoke.md.
The CSV should contain alpha=17, beta=23, gamma=42, total=82.
The markdown must include MANUAL_SCIENCE_PROXY_OK.
In the final answer include MANUAL_SCIENCE_PROXY_OK and both artifact filenames.
```

完成后检查 artifact：

```bash
./scripts/query-artifacts.sh 'cc_switch_manual_smoke%'
```

检查 DeepSeek thinking/tool-choice 错误计数：

```bash
./scripts/count-toolchoice-errors.sh
```

如果计数在一次新的 GUI 工具任务前后没有增加，说明兼容层没有再触发 Science dependency-extraction 失败。

## 已验证结果

本地实测环境：

- cc-switch proxy：`127.0.0.1:15721`
- Claude Science GUI：`http://localhost:55263/projects/proj_3e15ad38b187/frames/61137dc0-03f3-4576-836b-175b263918ca`
- provider：DeepSeek official Anthropic-compatible endpoint
- GUI marker：`TOOLCHOICE_REGRESSION6_OK`
- artifacts：
  - `cc_switch_toolchoice_regression6_20260701.csv`
  - `cc_switch_toolchoice_regression6_20260701.md`
- `Thinking mode does not support this tool_choice` 计数：运行前 11，运行后仍为 11

## 常见问题

### Science 日志里出现 401 profile fetch

如果 managed profile 使用的是 `cc-switch-proxy@local.invalid` / `PROXY_MANAGED`，Science 可能会记录 Claude.ai profile fetch 401。只要 GUI 能运行、`/v1/messages` 进入 cc-switch、工具和 artifacts 能完成，这不是主模型代理链路失败。

### GUI 提示 python, r, operon-mcp environments failed

这通常和 Science 自带环境或 MCP catalog 初始化有关。实际 Python tool 仍可能可用。以真实 Python tool run 和 artifact 保存结果为准。

### cc-switch 日志在哪里

看这个文件：

```text
~/.cc-switch/logs/cc-switch.log
```

关键字：

```text
/v1/messages
https://api.deepseek.com/anthropic/v1/messages
RECT-001
Thinking mode does not support this tool_choice
```

### Claude Science 日志在哪里

看今天的 managed profile 日志：

```text
~/.cc-switch/claude-science-proxy/logs/server-YYYYMMDD.log
```

关键字：

```text
[AgentService] Completed
[artifacts] saved
dependency-extraction
Thinking mode does not support this tool_choice
```

## 脚本

- `scripts/launch-science.sh`：创建 managed profile，按需启动 cc-switch，并启动 Claude Science。
- `scripts/doctor.sh`：只读诊断 CLI、managed profile、proxy port、Science status、日志和 DB。
- `scripts/start-science-shim.sh`：在 `127.0.0.1:15722` 启动本地 DeepSeek 兼容 shim。
- `scripts/stop-science-shim.sh`：停止本地 DeepSeek 兼容 shim。
- `scripts/stop-cc-switch-dev.sh`：停止由 `launch-science.sh` 自动启动的 cc-switch dev 进程。
- `scripts/count-toolchoice-errors.sh`：统计 Science 日志中的 DeepSeek thinking/tool-choice 错误。
- `scripts/query-artifacts.sh`：查询 managed profile DB 中的 artifact 记录。

`launch-science.sh` 只在 managed profile 下写 profile 文件。shim 启停脚本会在 managed profile 下写 pid/log 文件，并使用 `launchctl` 管理本地 shim 进程。它们不会读取、打印或保存真实第三方 API key。
