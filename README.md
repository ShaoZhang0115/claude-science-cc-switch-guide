# Claude Science via cc-switch

本仓库记录如何借助后续开发的 cc-switch 支持，让 Claude Science 使用第三方 Anthropic-compatible 模型作为主模型，而不是只替换科学工具模型。

适用版本：cc-switch PR [farion1231/cc-switch#4846](https://github.com/farion1231/cc-switch/pull/4846) 或包含同等功能的后续版本。

## 核心结论

Claude Science 的主模型请求会走 Anthropic `/v1/messages` 形态。cc-switch 兼容方案不是走 `managed_endpoints`，而是：

1. cc-switch 启动本机代理，默认 `http://127.0.0.1:15721`。
2. cc-switch 创建隔离的 Claude Science managed profile：`~/.cc-switch/claude-science-proxy`。
3. cc-switch 在该 profile 内写入本地 proxy-managed OAuth token，让 Science 能启动到可用状态。
4. cc-switch 用 `ANTHROPIC_BASE_URL=http://127.0.0.1:15721` 启动 Claude Science。
5. Claude Science GUI 的主模型请求进入 cc-switch，再由 cc-switch 转给当前选中的第三方 provider。

```mermaid
flowchart LR
  A["Claude Science GUI"] --> B["Claude Science daemon"]
  B --> C["ANTHROPIC_BASE_URL=http://127.0.0.1:15721"]
  C --> D["cc-switch proxy"]
  D --> E["Selected cc-switch provider"]
  E --> F["Third-party Anthropic-compatible API"]
```

## 需要用户配置什么

只需要配置三件事：

1. 安装 Claude Science CLI。
   - 默认路径：`~/.claude-science/bin/claude-science`
   - 如果不在默认路径，可设置：`CLAUDE_SCIENCE_BIN=/path/to/claude-science`

2. 在 cc-switch 里配置一个可用 Claude provider。
   - base URL 示例：`https://api.deepseek.com/anthropic`
   - API key 或 auth token 放在 cc-switch provider 配置里。
   - 不要把真实第三方 key 写进 Claude Science。

3. 通过 cc-switch 启动 Claude Science。
   - 使用 cc-switch UI 的 Claude Science 启动入口。
   - 不需要手动改 `~/.claude-science` 默认 profile。
   - 不需要手动配置 `managed_endpoints`。

## cc-switch 自动做什么

cc-switch 会自动管理下面的文件：

```text
~/.cc-switch/claude-science-proxy/
  config.toml
  encryption.key
  .oauth-tokens/local-dev.enc
  operon-cli.db
  logs/
```

启动时注入的环境变量：

```text
ANTHROPIC_BASE_URL=http://127.0.0.1:15721
ANTHROPIC_AUTH_TOKEN=PROXY_MANAGED
ANTHROPIC_API_KEY=PROXY_MANAGED
```

这里的 `PROXY_MANAGED` 不是上游真实凭据，只是让 Claude Science managed profile 通过本地登录状态检查。真实第三方模型凭据仍然只存在于 cc-switch provider 中。

## DeepSeek 兼容点

Claude Science 会触发一些 DeepSeek Anthropic-compatible endpoint 不接受的请求形态。cc-switch PR 中已处理：

- `thinking.type = "auto"` -> `thinking.type = "adaptive"`
- 有效 `tool_choice` 请求 -> 保留 `tool_choice`，同时禁用 top-level thinking 并移除 effort 字段
- reactive retry 时清理 thinking beta header，避免上游仍把请求视为 thinking mode

这解决的典型错误是：

```text
Thinking mode does not support this tool_choice
```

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

检查 tool_choice 错误计数：

```bash
./scripts/count-toolchoice-errors.sh
```

如果计数在一次新的 GUI 工具任务前后没有增加，说明 DeepSeek `thinking + tool_choice` 兼容层没有再触发 Science 后台 dependency-extraction 失败。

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

这通常和 Science 自带环境/MCP catalog 初始化有关。实际 Python tool 仍可能可用。以真实 Python tool run 和 artifact 保存结果为准。

### 什么时候需要看 cc-switch 日志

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

### 什么时候需要看 Science 日志

看今天的日志：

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

- `scripts/doctor.sh`：只读诊断 CLI、profile、proxy port、Science status、日志和 DB。
- `scripts/count-toolchoice-errors.sh`：统计 Science 日志中的 DeepSeek `tool_choice` thinking 错误。
- `scripts/query-artifacts.sh`：查询 managed profile DB 中的 artifact 文件、checksum 和 frame。

所有脚本默认只读，不会发送模型请求，不会修改 profile，不会读取或打印真实 API key。

