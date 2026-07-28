# GitNexus 本地 MCP 使用说明

GitNexus 仅用于 QuantDinger 的本地、非商业开发测试和技术评估。当前项目固定使用 GitNexus `1.6.9`；该软件采用 PolyForm Noncommercial 1.0.0 许可，商业或生产用途前必须先取得相应许可。

## 安装与启用

在 QuantDinger 工作树根目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/install_gitnexus.ps1
powershell -ExecutionPolicy Bypass -File scripts/enable_gitnexus.ps1
```

安装脚本只会把固定版本安装到被忽略的 `.local_tools/gitnexus/`。启用脚本为当前工作树配置 `.githooks`，并在缺少索引时执行首次索引；不要全局安装 GitNexus，也不要把本地依赖提交到仓库。

## 索引与更新

索引持久化在被忽略的 `.gitnexus/` 目录，日志在 `.gitnexus/logs/reindex.log`。提交后的钩子会请求增量更新；需要手动更新或恢复时执行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/gitnexus_reindex.ps1
# 需要完整重建当前索引时：
powershell -ExecutionPolicy Bypass -File scripts/gitnexus_reindex.ps1 -Force
```

不要删除 `.gitnexus/`、日志或其他本地数据来“修复”问题。若仓库上下文报告索引 stale，请先运行上面的强制重建命令，再重新读取 `gitnexus://repo/QuantDinger/context`。如仍失败，保留日志并交给后续排查。

`scripts/gitnexus_reindex.ps1` 调用分析时必须保留 `--skip-agents-md` 和 `--skip-skills`：不得生成、覆盖或修改项目的 `AGENTS.md`。

## 配置 Codex MCP

复制 `gitnexus-mcp.example.toml` 的结构到本工作树被忽略的 `.codex/config.toml`，将 `command` 和第一个 `args` 路径替换为本机的绝对路径。该本机文件不含密钥，也不应提交。

GitNexus 使用 stdio MCP：不要配置 HTTP 服务、端口或远程 URL。修改 `.codex/config.toml` 后，必须完全重启 Codex MCP 客户端/会话，新的 MCP 进程才会读取配置。

## 策略代码查询建议

先读取 `gitnexus://repos` 确认仓库及索引，再读取 `gitnexus://repo/QuantDinger/context`。随后按需要调用只读工具：

- `list_repos`：确认可用仓库；
- `context`：获取策略、运行时或回测相关符号的 360 度上下文；
- `impact`：在修改策略逻辑前检查调用影响；
- `cypher`：执行只读图查询；
- `check`：运行只读结构检查。

示例问题：`strategy_v2 的信号如何进入 runtime？`、`修改 backtest 的订单处理会影响哪些模块？`。先用 `list_repos`、资源上下文或 `context` 缩小范围；若关键字查询触发 FTS 的 UTF-8 错误，改用 `list_repos`、资源读取、`context` 或受限的 `cypher`，并把该限制留给 Task 5 处理。

## 协议验证

配置后应以 stdio MCP 客户端完成协议层验证，而不只是确认进程存在：

1. `initialize` 成功；
2. `tools/list` 和 `resources/list` 返回非空；
3. `resources/read` 读取 `gitnexus://repos` 并包含 QuantDinger；
4. `resources/read` 读取 `gitnexus://repo/QuantDinger/context` 并确认已有且非 stale 的索引；
5. 至少执行一次只读工具调用，例如 `tools/call` 的 `list_repos`。

这些检查均不启动 HTTP 服务。
