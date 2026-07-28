$ErrorActionPreference = "Stop"

$wrapperSource = Join-Path $PSScriptRoot "gitnexus_reindex.ps1"
$powershell = (Get-Command powershell.exe -ErrorAction Stop).Source
$stubNodeBinary = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-reindex-stub-node-$PID.exe"

Add-Type -TypeDefinition @"
using System;
using System.IO;
public class GitNexusReindexStubNode {
    public static int Main(string[] args) {
        var argumentLog = Environment.GetEnvironmentVariable("GITNEXUS_STUB_ARGUMENT_LOG");
        if (!String.IsNullOrEmpty(argumentLog)) {
            File.WriteAllLines(argumentLog, args);
        }
        if (Environment.GetEnvironmentVariable("GITNEXUS_STUB_STDERR") == "1") {
            Console.Error.WriteLine("GitNexus stub non-fatal stderr warning");
        }
        var exitCodeText = Environment.GetEnvironmentVariable("GITNEXUS_STUB_EXIT_CODE");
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
        [bool]$LogTargetIsDirectory = $false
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
        $oldErrorActionPreference = $ErrorActionPreference
        try {
            $env:GITNEXUS_STUB_ARGUMENT_LOG = $argumentLog
            $env:GITNEXUS_STUB_EXIT_CODE = $StubExitCode
            $env:GITNEXUS_STUB_STDERR = "1"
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
            NodeArguments = if (Test-Path $argumentLog) { @(Get-Content -LiteralPath $argumentLog) } else { @() }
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
    Assert-True ($normal.ExitCode -eq 0) "non-fatal CLI stderr should not fail reindex: $($normal.Output)"
    Assert-True ($normal.NodeArguments.Count -eq 5) "normal reindex should pass exactly five node arguments: $($normal.NodeArguments -join ', ')"
    Assert-True ((($normal.NodeArguments[1..4]) -join "|") -ceq ((@("analyze", $normal.RepoRoot, "--skip-agents-md", "--skip-skills")) -join "|")) "normal reindex arguments should include both skip flags: $($normal.NodeArguments -join ', ')"

    $force = Invoke-ReindexCase -Force $true
    Assert-True ($force.ExitCode -eq 0) "forced reindex should succeed: $($force.Output)"
    Assert-True ($force.NodeArguments.Count -eq 6) "forced reindex should append exactly one argument: $($force.NodeArguments -join ', ')"
    Assert-True ($force.NodeArguments[5] -ceq "--force") "-Force should append --force: $($force.NodeArguments -join ', ')"

    $lockContention = Invoke-ReindexCase -HoldLock $true
    Assert-True ($lockContention.ExitCode -eq 0) "lock contention should exit zero: $($lockContention.Output)"
    Assert-True ($lockContention.Output -match "GitNexus reindex already running; skipping\.") "lock contention should print the skip message: $($lockContention.Output)"
    Assert-True ($lockContention.NodeArguments.Count -eq 0) "lock contention must not invoke the CLI"

    $cliFailure = Invoke-ReindexCase -StubExitCode 7
    Assert-True ($cliFailure.ExitCode -ne 0) "non-zero CLI exit should fail the wrapper"
    Assert-True $cliFailure.LockReleased "CLI failure must release the lock"

    $logFailure = Invoke-ReindexCase -LogTargetIsDirectory $true
    Assert-True ($logFailure.ExitCode -ne 0) "unwritable log target should fail the wrapper"
    Assert-True $logFailure.LockReleased "log failure must release the lock"

    Write-Output "GitNexus reindex integration tests passed."
}
finally {
    Remove-Item -LiteralPath $stubNodeBinary -Force -ErrorAction SilentlyContinue
}
