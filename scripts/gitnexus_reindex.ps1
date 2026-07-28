param(
    [switch]$Force,
    [ValidateRange(0, 3600)][int]$LockWaitSeconds = 300,
    [ValidateRange(1, 60000)][int]$LockRetryMilliseconds = 1000
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
. (Join-Path $PSScriptRoot "git_resolver.ps1")
$git = Resolve-GitExecutable
Add-GitDirectoryToPath -GitExecutable $git

$nodeRoot = $null
$candidateRoot = Split-Path $repoRoot -Parent
while ($candidateRoot) {
    $candidateNodeRoot = Join-Path $candidateRoot ".tools\node-v22.23.1-win-x64"
    $candidateNode = Join-Path $candidateNodeRoot "node.exe"
    if (Test-Path $candidateNode) { $nodeRoot = $candidateNodeRoot; $node = $candidateNode; break }
    $parentRoot = Split-Path $candidateRoot -Parent
    if ($parentRoot -eq $candidateRoot) { break }
    $candidateRoot = $parentRoot
}
if (-not $nodeRoot) { throw "Workspace Node runtime not found while searching ancestor directories above: $repoRoot" }

$cli = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
if (-not (Test-Path $cli)) { throw "Project-local GitNexus CLI not found: $cli" }

$gitnexusRoot = Join-Path $repoRoot ".gitnexus"
$logDirectory = Join-Path $gitnexusRoot "logs"
$logPath = Join-Path $logDirectory "reindex.log"
$lockPath = Join-Path $gitnexusRoot "reindex.lock"
$backupsRoot = Join-Path $gitnexusRoot "backups"
New-Item -ItemType Directory -Force -Path $logDirectory, $backupsRoot | Out-Null

function Get-CurrentHead {
    $head = (& $git -C $repoRoot rev-parse HEAD 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($head)) { throw "Failed to resolve the current repository HEAD." }
    return $head
}

function Get-IndexEntries {
    Get-ChildItem -LiteralPath $gitnexusRoot -Force | Where-Object { $_.Name -notin @("backups", "reindex.lock") }
}

function New-GitNexusSnapshot {
    $head = Get-CurrentHead
    $snapshotName = "$(Get-Date -Format 'yyyyMMddHHmmssfff')-$($head.Substring(0, 12))"
    $snapshotPath = Join-Path $backupsRoot $snapshotName
    New-Item -ItemType Directory -Force -Path $snapshotPath | Out-Null
    try {
        foreach ($entry in Get-IndexEntries) { Copy-Item -LiteralPath $entry.FullName -Destination $snapshotPath -Recurse -Force -ErrorAction Stop }
        [ordered]@{ head = $head; created_at_utc = (Get-Date).ToUniversalTime().ToString("o") } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $snapshotPath "snapshot.json") -Encoding UTF8 -NoNewline
        return $snapshotPath
    }
    catch { throw "Unable to create a safe GitNexus snapshot before forced recovery: $($_.Exception.Message)" }
}

function Restore-GitNexusSnapshot {
    param([Parameter(Mandatory = $true)][string]$SnapshotPath)
    $failedRebuildPath = Join-Path $SnapshotPath "failed-rebuild"
    New-Item -ItemType Directory -Force -Path $failedRebuildPath | Out-Null
    foreach ($entry in Get-IndexEntries) { Move-Item -LiteralPath $entry.FullName -Destination $failedRebuildPath -Force -ErrorAction Stop }
    foreach ($entry in Get-ChildItem -LiteralPath $SnapshotPath -Force | Where-Object { $_.Name -notin @("failed-rebuild", "snapshot.json") }) {
        Copy-Item -LiteralPath $entry.FullName -Destination $gitnexusRoot -Recurse -Force -ErrorAction Stop
    }
}

function Test-KnownGitNexusFtsIncrementalFailure {
    param([string]$Output)
    return $Output -match "FTS index 'file_fts' is inconsistent: document for node offset \d+ is missing during delete\. Drop and recreate the FTS index\."
}

function Invoke-GitNexusAnalyze {
    param([string[]]$Arguments)
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = @(& $node $cli @Arguments 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $previousErrorActionPreference }
    $output | Tee-Object -FilePath $logPath -Append | Out-Null
    return [pscustomobject]@{ ExitCode = $exitCode; Output = ($output | Out-String) }
}

$lock = $null
try {
    $deadline = (Get-Date).ToUniversalTime().AddSeconds($LockWaitSeconds)
    while (-not $lock) {
        try { $lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) }
        catch [System.IO.IOException] {
            if ((Get-Date).ToUniversalTime() -ge $deadline) { throw "Timed out waiting $LockWaitSeconds seconds for the GitNexus reindex lock." }
            $remainingMilliseconds = [Math]::Max(1, [int](($deadline - (Get-Date).ToUniversalTime()).TotalMilliseconds))
            Start-Sleep -Milliseconds ([Math]::Min($LockRetryMilliseconds, $remainingMilliseconds))
        }
    }

    $head = Get-CurrentHead
    Write-Output "GitNexus reindexing HEAD $head"
    $arguments = @("analyze", $repoRoot, "--skip-agents-md", "--skip-skills")
    $explicitForceSnapshotPath = $null
    if ($Force) {
        $arguments += "--force"
        $explicitForceSnapshotPath = New-GitNexusSnapshot
        Write-Output "GitNexus snapshot saved to $explicitForceSnapshotPath before explicit forced rebuild"
    }
    $result = Invoke-GitNexusAnalyze -Arguments $arguments
    if ($result.ExitCode -ne 0 -and -not $Force) {
        if (-not (Test-KnownGitNexusFtsIncrementalFailure -Output $result.Output)) { throw "GitNexus incremental reindex failed without a recognized safe recovery signature. See $logPath" }
        $snapshotPath = New-GitNexusSnapshot
        Write-Warning "Recognized GitNexus 1.6.9 FTS incremental failure; snapshot saved to $snapshotPath before one forced recovery attempt."
        $result = Invoke-GitNexusAnalyze -Arguments ($arguments + "--force")
        if ($result.ExitCode -ne 0) {
            try { Restore-GitNexusSnapshot -SnapshotPath $snapshotPath }
            catch { throw "Forced GitNexus recovery failed and the snapshot could not be restored from ${snapshotPath}: $($_.Exception.Message)" }
            throw "Forced GitNexus recovery failed; the prior index was restored from ${snapshotPath}. See $logPath"
        }
    }
    if ($result.ExitCode -ne 0) {
        if ($Force -and $explicitForceSnapshotPath) {
            try { Restore-GitNexusSnapshot -SnapshotPath $explicitForceSnapshotPath }
            catch { throw "Explicit forced GitNexus rebuild failed and the snapshot could not be restored from ${explicitForceSnapshotPath}: $($_.Exception.Message)" }
            throw "Explicit forced GitNexus rebuild failed; the prior index was restored from ${explicitForceSnapshotPath}. See $logPath"
        }
        throw "GitNexus reindex failed. See $logPath"
    }
}
finally { if ($lock) { $lock.Dispose() } }
