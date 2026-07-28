# GitNexus 本地代码智能接入设计

## 目标

在 QuantDinger 本地开发测试环境中安装并启用 GitNexus，为策略代码、策略运行时、回测和交易适配器提供结构理解、调用链分析、影响分析和提交后增量索引能力。

本接入仅用于本地非商业开发测试与技术评估，遵守 GitNexus PolyForm Noncommercial 1.0.0 许可；不得直接用于商业生产环境。

## 成功标准

1. GitNexus 使用固定版本 `1.6.9`，安装在仓库忽略的项目本地工具目录中。
2. QuantDinger 仓库完成首次索引，并生成持久化的 `.gitnexus/` 本地索引。
3. GitNexus MCP 能列出 QuantDinger 仓库、读取仓库上下文并执行代码结构查询。
4. 能查询策略相关模块、调用链、执行流程和变更影响。
5. 每次 Git 提交完成后自动执行增量索引。
6. 自动索引失败只告警，不破坏已经完成的 Git 提交。
7. 不上传源代码、不暴露公网端口、不修改已有 `AGENTS.md` 内容。

## 方案选择

采用“项目隔离安装 + 仓库级自动索引 + MCP 按需启动”。

不采用全局 npm 安装，避免与其他项目共享或漂移 GitNexus 版本。不以 Docker 常驻服务作为核心运行方式，避免 Windows 仓库挂载、Git 元数据访问和提交钩子调用复杂化。

## 安装布局

- Node.js：复用工作区已有 Node.js `22.23.1`。
- GitNexus：安装到 `QuantDinger/.local_tools/gitnexus/`。
- 索引：保存到 `QuantDinger/.gitnexus/`。
- Git hook：保存到受版本控制的 `QuantDinger/.githooks/post-commit`。
- 更新脚本：保存到 `QuantDinger/scripts/gitnexus_reindex.ps1`。
- 验证脚本：保存到 `QuantDinger/scripts/verify_gitnexus.ps1`。
- MCP 示例与说明：保存到 `QuantDinger/docs/agent/`。

`.local_tools/` 已被现有 `.gitignore` 忽略；新增 `.gitnexus/` 忽略规则，索引数据不进入版本控制。

## 索引范围

索引整个 QuantDinger Git 仓库，以保留跨模块依赖和调用链。验收重点覆盖：

- `backend_api_python/app/services/strategy_v2/`
- `backend_api_python/app/services/strategy_runtime/`
- `backend_api_python/app/services/backtest_execution.py`
- `backend_api_python/app/routes/backtest_center.py`
- `backend_api_python/app/services/live_trading/`
- `backend_api_python/app/routes/agent_v1/strategies.py`
- `backend_api_python/app/routes/agent_v1/backtests.py`
- 对应测试、迁移和策略开发文档

GitNexus 分析命令必须使用 `--skip-agents-md`，避免覆盖 QuantDinger 已有代理规则。不默认生成或覆盖 GitNexus agent skills。

## 提交后增量索引

仓库设置 `core.hooksPath=.githooks`。`post-commit` 调用 PowerShell 更新脚本：

1. 解析仓库绝对路径。
2. 检查项目本地 GitNexus CLI 是否存在。
3. 使用文件锁阻止并发重建。
4. 执行 `gitnexus analyze <repo> --skip-agents-md`。
5. 将日志写入被忽略的 `.gitnexus/logs/`。
6. 成功时静默完成；失败时向终端输出简短警告并返回，不影响已经创建的提交。

更新脚本不删除索引，不修改源码，不自动安装依赖。

## MCP 接入

MCP 使用 stdio 按需启动，不暴露 HTTP 端口。项目文档提供 Codex 项目级配置：

```toml
[mcp_servers.gitnexus]
command = "<workspace-node.exe>"
args = ["<repo>/.local_tools/gitnexus/node_modules/gitnexus/dist/cli/index.js", "mcp"]
```

实际配置文件属于本地工具状态，保持在被忽略的 `.codex/` 下；提交可复用的示例和配置说明，不提交用户级绝对路径或秘密。

## 安全与隐私

- 所有索引和查询在本机执行。
- 不启动公网监听。
- 不向 GitNexus 配置 LLM API Key。
- `.gitnexus/`、日志和本地依赖不提交。
- 安装时设置 `GITNEXUS_SKIP_OPTIONAL_GRAMMARS=1`，避免不需要的原生语法包构建。
- 固定依赖版本，禁止 `latest` 漂移。
- 不执行 GitNexus 清理或删除命令。

## 验证

验证脚本检查：

1. Node 和固定版 GitNexus CLI 可执行。
2. `.gitnexus/` 索引存在。
3. GitNexus 能识别 QuantDinger 仓库且索引不是 stale。
4. MCP 初始化、工具列表和资源列表可读取。
5. 策略入口、策略运行时和回测执行路径可被检索。
6. `post-commit` hook 已启用。

自动提交验收使用临时测试分支或可回收的空提交，验证索引更新时间发生变化；验收后不删除用户数据，不重写历史。

## 运维

- 手动更新：`powershell -ExecutionPolicy Bypass -File scripts/gitnexus_reindex.ps1`
- 状态验证：`powershell -ExecutionPolicy Bypass -File scripts/verify_gitnexus.ps1`
- GitNexus 版本升级必须修改固定版本、重新安装并重新执行完整验证。
- 商业使用前必须取得相应 GitNexus 商业许可。
