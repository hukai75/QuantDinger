param([string]$FtsProbeWarning)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$node = $null
$candidateRoot = Split-Path $repoRoot -Parent
while ($candidateRoot -and -not $node) {
    $candidateNode = Join-Path $candidateRoot ".tools\node-v22.23.1-win-x64\node.exe"
    if (Test-Path $candidateNode) { $node = $candidateNode; break }
    $parentRoot = Split-Path $candidateRoot -Parent
    if ($parentRoot -eq $candidateRoot) { break }
    $candidateRoot = $parentRoot
}
if (-not $node) { throw "Workspace Node runtime not found above: $repoRoot" }

$cli = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
$indexPath = Join-Path $repoRoot ".gitnexus"
$metadataPath = Join-Path $indexPath "gitnexus.json"
$reportDirectory = Join-Path $repoRoot "reports"
# This is a local, ignored runtime artifact. Generate it after the final code commit.
$reportPath = Join-Path $reportDirectory "gitnexus-strategy-acceptance.json"
. (Join-Path $PSScriptRoot "git_resolver.ps1")
$git = Resolve-GitExecutable
Add-GitDirectoryToPath -GitExecutable $git

if (-not (Test-Path $cli)) { throw "Project-local GitNexus CLI not found." }
if (-not (Test-Path $indexPath)) { throw "GitNexus index directory .gitnexus is absent." }
if (-not (Test-Path $metadataPath)) { throw "GitNexus metadata is absent." }
if (-not (Test-Path $git)) { throw "Git executable was not found." }

function Invoke-GitNexusJson {
    param([string[]]$Arguments)
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $text = (& $node $cli @Arguments 2>$null | Out-String).Trim()
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($LASTEXITCODE -ne 0) { throw "GitNexus command failed: $($Arguments -join ' ')" }
    if ([string]::IsNullOrWhiteSpace($text)) { throw "GitNexus command returned no JSON: $($Arguments -join ' ')" }
    try { return ($text | ConvertFrom-Json) }
    catch { throw "GitNexus command returned invalid JSON: $($Arguments -join ' ')" }
}

function Test-McpProtocol {
    $sdkClient = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\@modelcontextprotocol\sdk\dist\esm\client\index.js"
    $sdkTransport = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\@modelcontextprotocol\sdk\dist\esm\client\stdio.js"
    if (-not (Test-Path $sdkClient) -or -not (Test-Path $sdkTransport)) { throw "GitNexus MCP client runtime is missing." }
    $mcpClientScript = @"
const { pathToFileURL } = await import("node:url");
const { Client } = await import(pathToFileURL(process.argv[2]).href);
const { StdioClientTransport } = await import(pathToFileURL(process.argv[3]).href);
const client = new Client({ name: "gitnexus-acceptance", version: "1.0" }, { capabilities: {} });
const transport = new StdioClientTransport({ command: process.execPath, args: [process.argv[4], "mcp"], stderr: "pipe" });
await client.connect(transport);
const tools = await client.listTools();
const repos = await client.readResource({ uri: "gitnexus://repos" });
const listed = await client.callTool({ name: "list_repos", arguments: {} });
console.log(JSON.stringify({ server: client.getServerVersion(), tool_count: tools.tools.length, repos, listed }));
await transport.close();
"@
    $encodedClientScript = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($mcpClientScript))
    $evalClientScript = "new Function('return (async()=>{' + Buffer.from(process.argv[1], 'base64').toString() + '})()')()"
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $mcpOutput = @(& $node --input-type=module -e $evalClientScript $encodedClientScript $sdkClient $sdkTransport $cli 2>&1)
        $mcpExitCode = $LASTEXITCODE
        $jsonLines = @($mcpOutput | ForEach-Object { $_.ToString() } | Where-Object { $_.TrimStart().StartsWith("{") })
        if ($jsonLines.Count -eq 0) { throw "MCP protocol client produced no JSON: $($mcpOutput | Out-String)" }
        $text = ($jsonLines | Select-Object -Last 1).Trim()
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($mcpExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($text)) { throw "MCP protocol client failed." }
    try { $result = $text | ConvertFrom-Json } catch { throw "MCP protocol client returned invalid JSON." }
    if ($result.server.name -ne "gitnexus" -or $result.server.version -ne "1.6.9") { throw "MCP initialize did not identify GitNexus 1.6.9." }
    if ($result.tool_count -lt 1) { throw "MCP tools/list returned no tools." }
    if (($result | ConvertTo-Json -Depth 12 -Compress) -notmatch 'QuantDinger') { throw "MCP repository discovery did not include QuantDinger." }
    return @{ protocol = "2025-03-26"; tool_count = $result.tool_count; repository_listed = $true }
}
$version = (& $node $cli --version 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $version -ne "1.6.9") { throw "GitNexus CLI version must equal 1.6.9; got '$version'." }
$hooksPath = (& $git -C $repoRoot config --worktree --get core.hooksPath 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $hooksPath -ne ".githooks") { throw "core.hooksPath must equal .githooks." }
$metadata = Get-Content -Raw -Encoding UTF8 $metadataPath | ConvertFrom-Json
$head = (& $git -C $repoRoot rev-parse HEAD | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $metadata.lastCommit -ne $head -or [string]::IsNullOrWhiteSpace($metadata.indexedAt)) { throw "GitNexus index is stale or lacks indexedAt metadata." }

$mcp = Test-McpProtocol
$strategyQuery = Invoke-GitNexusJson @("cypher", "MATCH (n:Folder {name: 'strategy_v2'}) RETURN n.name AS name, n.filePath AS filePath LIMIT 5")
$runtimeQuery = Invoke-GitNexusJson @("cypher", "MATCH (n:Class {name: 'StrategyV2BacktestRunner'}) WHERE n.filePath = 'backend_api_python/app/services/strategy_v2/runtime.py' RETURN n.name AS name, n.filePath AS filePath LIMIT 5")
$backtestQuery = Invoke-GitNexusJson @("cypher", "MATCH (n) WHERE n.filePath CONTAINS 'backtest_engine' RETURN n.name AS name, n.filePath AS filePath LIMIT 5")
$liveQuery = Invoke-GitNexusJson @("cypher", "MATCH (n) WHERE n.filePath CONTAINS 'live_trading' RETURN n.name AS name, n.filePath AS filePath LIMIT 5")
$impact = Invoke-GitNexusJson @("impact", "run", "-f", "backend_api_python/app/services/strategy_v2/runtime.py", "-l", "20")
foreach ($check in @(@{ Name = "strategy_v2"; Result = $strategyQuery }, @{ Name = "strategy_runtime"; Result = $runtimeQuery }, @{ Name = "backtest_execution"; Result = $backtestQuery }, @{ Name = "live_trading_adapter"; Result = $liveQuery })) {
    if ($check.Result.row_count -lt 1) { throw "Structural query returned no results: $($check.Name)." }
}
if ($impact.impactedCount -lt 1) { throw "Impact query for strategy_v2/runtime.py returned no related symbols or processes." }

$fts = @{ available = $false; limitation = $null }
if ($PSBoundParameters.ContainsKey("FtsProbeWarning")) {
    $ftsQuery = [pscustomobject]@{ warning = $FtsProbeWarning }
}
else {
    $ftsQuery = Invoke-GitNexusJson @("query", "strategy_v2")
}
$warning = [string]$ftsQuery.warning
$knownFtsDegradationWarning = "FTS indexes missing $([char]0x2014) keyword search degraded. Run: gitnexus analyze --repair-fts (or gitnexus analyze --force) to rebuild indexes."
if ($ftsQuery.PSObject.Properties.Name -contains "error" -and -not [string]::IsNullOrWhiteSpace([string]$ftsQuery.error)) {
    throw "GitNexus FTS query returned an error: $($ftsQuery.error)"
}
if ($warning -eq $knownFtsDegradationWarning) {
    $fts.limitation = $warning
}
elseif (-not [string]::IsNullOrWhiteSpace($warning)) {
    throw "Unexpected GitNexus FTS warning: $warning"
}
else {
    $fts.available = $true
}
$report = [ordered]@{
    schema_version = 1
    generated_at_utc = (Get-Date).ToUniversalTime().ToString("o")
    repository = "QuantDinger"
    cli_version = $version
    index = @{ exists = $true; fresh = $true; head_commit = $head; indexed_at = $metadata.indexedAt }
    hooks = @{ core_hooks_path = $hooksPath }
    mcp = $mcp
    structural_queries = @{
        strategy_v2 = @{ passed = $true; row_count = $strategyQuery.row_count }
        strategy_runtime = @{ passed = $true; row_count = $runtimeQuery.row_count }
        backtest_execution = @{ passed = $true; row_count = $backtestQuery.row_count }
        live_trading_adapter = @{ passed = $true; row_count = $liveQuery.row_count }
        impact_strategy_v2_runtime = @{ passed = $true; impacted_count = $impact.impactedCount; processes_affected = $impact.summary.processes_affected }
    }
    fts = $fts
}
New-Item -ItemType Directory -Force -Path $reportDirectory | Out-Null
$report | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -NoNewline $reportPath
Write-Output "GitNexus acceptance passed. Local runtime report: reports/gitnexus-strategy-acceptance.json"
