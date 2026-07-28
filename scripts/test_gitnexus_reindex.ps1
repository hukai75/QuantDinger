$ErrorActionPreference = "Stop"

$wrapperSource = Join-Path $PSScriptRoot "gitnexus_reindex.ps1"
$resolverSource = Join-Path $PSScriptRoot "git_resolver.ps1"
$powershell = (Get-Command powershell.exe -ErrorAction Stop).Source
$stubNodeBinary = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-reindex-stub-node-$PID.exe"

Add-Type -TypeDefinition @"
using System;
using System.IO;
public class GitNexusReindexStubNode {
    public static int Main(string[] args) {
        var argumentLog = Environment.GetEnvironmentVariable("GITNEXUS_STUB_ARGUMENT_LOG");
        if (!String.IsNullOrEmpty(argumentLog)) {
            File.AppendAllText(argumentLog, String.Join("|", args) + Environment.NewLine);
        }
        if (Environment.GetEnvironmentVariable("GITNEXUS_STUB_STDERR") == "1") {
            Console.Error.WriteLine("GitNexus stub non-fatal stderr warning");
        }
        var exitCodeText = Environment.GetEnvironmentVariable("GITNEXUS_STUB_EXIT_CODE");
        var sequence = Environment.GetEnvironmentVariable("GITNEXUS_STUB_EXIT_SEQUENCE");
        if (!String.IsNullOrEmpty(sequence) && !String.IsNullOrEmpty(argumentLog)) {
            var values = sequence.Split(',');
            var call = Math.Max(0, File.ReadAllLines(argumentLog).Length - 1);
            exitCodeText = values[Math.Min(call, values.Length - 1)];
        }
        int exitCode;
        return Int32.TryParse(exitCodeText, out exitCode) ? exitCode : 0;
    }
}
"@ -OutputAssembly $stubNodeBinary -OutputType ConsoleApplication

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-ReindexCase {
    param(
        [bool]$Force = $false,
        [int]$StubExitCode = 0,
        [bool]$HoldLock = $false,
        [bool]$LogTargetIsDirectory = $false,
        [string]$StubExitSequence = $null
    )

    $caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-reindex-test-$([guid]::NewGuid())"
    $workspaceRoot = Join-Path $caseRoot "workspace"
    $repoRoot = Join-Path $workspaceRoot "QuantDinger\.worktrees\feature"
    $scriptsRoot = Join-Path $repoRoot "scripts"
    $nodeRoot = Join-Path $workspaceRoot ".tools\node-v22.23.1-win-x64"
    $cli = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
    $argumentLog = Join-Path $caseRoot "node-arguments.txt"
    $gitnexusRoot = Join-Path $repoRoot ".gitnexus"
    $lockPath = Join-Path $gitnexusRoot "reindex.lock"
    $heldLock = $null

    try {
        New-Item -ItemType Directory -Force -Path $scriptsRoot, $nodeRoot, (Split-Path $cli -Parent), $gitnexusRoot | Out-Null
        Copy-Item $wrapperSource (Join-Path $scriptsRoot "gitnexus_reindex.ps1")
        Copy-Item $resolverSource (Join-Path $scriptsRoot "git_resolver.ps1")
        Copy-Item $stubNodeBinary (Join-Path $nodeRoot "node.exe")
        Set-Content -LiteralPath $cli -Value "// GitNexus stub entrypoint" -Encoding ascii

        if ($LogTargetIsDirectory) {
            New-Item -ItemType Directory -Force -Path (Join-Path $gitnexusRoot "logs\reindex.log") | Out-Null
        }
        if ($HoldLock) {
            $heldLock = [System.IO.File]::Open(
                $lockPath,
                [System.IO.FileMode]::OpenOrCreate,
                [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None
            )
        }

        $oldArgumentLog = $env:GITNEXUS_STUB_ARGUMENT_LOG
        $oldExitCode = $env:GITNEXUS_STUB_EXIT_CODE
        $oldStderr = $env:GITNEXUS_STUB_STDERR
        $oldSequence = $env:GITNEXUS_STUB_EXIT_SEQUENCE
        $oldErrorActionPreference = $ErrorActionPreference
        try {
            $env:GITNEXUS_STUB_ARGUMENT_LOG = $argumentLog
            $env:GITNEXUS_STUB_EXIT_CODE = $StubExitCode
            $env:GITNEXUS_STUB_STDERR = "1"
            $env:GITNEXUS_STUB_EXIT_SEQUENCE = $StubExitSequence
            $ErrorActionPreference = "Continue"
            $wrapperArguments = @()
            if ($Force) {
                $wrapperArguments += "-Force"
            }
            $output = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "gitnexus_reindex.ps1") @wrapperArguments 2>&1 | Out-String)
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $oldErrorActionPreference
            $env:GITNEXUS_STUB_ARGUMENT_LOG = $oldArgumentLog
            $env:GITNEXUS_STUB_EXIT_CODE = $oldExitCode
            $env:GITNEXUS_STUB_STDERR = $oldStderr
            $env:GITNEXUS_STUB_EXIT_SEQUENCE = $oldSequence
            if ($heldLock) {
                $heldLock.Dispose()
                $heldLock = $null
            }
        }

        $probeLock = [System.IO.File]::Open(
            $lockPath,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
        $probeLock.Dispose()

        [pscustomobject]@{
            ExitCode = $exitCode
            Output = $output
            NodeCalls = if (Test-Path $argumentLog) { @(Get-Content -LiteralPath $argumentLog) } else { @() }
            RepoRoot = $repoRoot
            LockReleased = $true
        }
    }
    finally {
        if ($heldLock) {
            $heldLock.Dispose()
        }
        $tempRoot = [System.IO.Path]::GetTempPath().TrimEnd('\\')
        if (-not $caseRoot.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove non-temporary test path: $caseRoot"
        }
        Remove-Item -LiteralPath $caseRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

try {
    $normal = Invoke-ReindexCase
    Assert-True ($normal.ExitCode -eq 0) "normal reindex should succeed: $($normal.Output)"
    Assert-True ($normal.NodeCalls.Count -eq 1) "normal reindex should invoke node exactly once"
    Assert-True (@($normal.NodeCalls)[0] -match 'analyze\|.*--skip-agents-md\|--skip-skills$') "normal arguments were incorrect: $($normal.NodeCalls -join ', ')"

    $fallback = Invoke-ReindexCase -StubExitSequence "7,0"
    Assert-True ($fallback.ExitCode -eq 0) "incremental failure should recover with --force: $($fallback.Output)"
    Assert-True ($fallback.NodeCalls.Count -eq 2) "fallback must invoke node exactly twice"
    Assert-True (@($fallback.NodeCalls)[0] -notmatch '--force') "first fallback call must be incremental"
    Assert-True (@($fallback.NodeCalls)[1] -match '--force$') "second fallback call must be forced"
    Assert-True $fallback.LockReleased "fallback must release the lock"

    $forcedFailure = Invoke-ReindexCase -Force $true -StubExitSequence "7,0"
    Assert-True ($forcedFailure.ExitCode -ne 0) "forced failure must remain non-zero"
    Assert-True ($forcedFailure.NodeCalls.Count -eq 1) "-Force failure must not retry"
    Assert-True $forcedFailure.LockReleased "forced failure must release the lock"

    $lockContention = Invoke-ReindexCase -HoldLock $true
    Assert-True ($lockContention.ExitCode -eq 0) "lock contention should exit zero: $($lockContention.Output)"
    Assert-True ($lockContention.NodeCalls.Count -eq 0) "lock contention must not invoke the CLI"
    $logFailure = Invoke-ReindexCase -LogTargetIsDirectory $true
    Assert-True ($logFailure.ExitCode -ne 0) "unwritable log target should fail the wrapper"
    Assert-True $logFailure.LockReleased "log failure must release the lock"

    Write-Output "GitNexus reindex integration tests passed."
}
finally {
    Remove-Item -LiteralPath $stubNodeBinary -Force -ErrorAction SilentlyContinue
}
