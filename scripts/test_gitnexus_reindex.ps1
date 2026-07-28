$ErrorActionPreference = "Stop"

$wrapperSource = Join-Path $PSScriptRoot "gitnexus_reindex.ps1"
$resolverSource = Join-Path $PSScriptRoot "git_resolver.ps1"
$powershell = (Get-Command powershell.exe -ErrorAction Stop).Source
$git = "C:\Program Files\Git\cmd\git.exe"
if (-not (Test-Path $git)) { throw "Git fallback fixture requires standard Git for Windows." }
$stubNodeBinary = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-reindex-stub-node-$PID.exe"

Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Threading;
public class GitNexusReindexStubNode {
    public static int Main(string[] args) {
        var argumentLog = Environment.GetEnvironmentVariable("GITNEXUS_STUB_ARGUMENT_LOG");
        if (String.IsNullOrEmpty(argumentLog) && args.Length > 2) { argumentLog = Path.Combine(args[2], ".gitnexus", "stub-arguments.log"); }
        if (!String.IsNullOrEmpty(argumentLog)) {
            File.AppendAllText(argumentLog, String.Join("|", args) + Environment.NewLine);
        }
        if (Environment.GetEnvironmentVariable("GITNEXUS_STUB_STDERR") == "1") {
            Console.Error.WriteLine("GitNexus stub non-fatal stderr warning");
        }
        var exitCodeText = Environment.GetEnvironmentVariable("GITNEXUS_STUB_EXIT_CODE");
        var sequence = Environment.GetEnvironmentVariable("GITNEXUS_STUB_EXIT_SEQUENCE");
        var outputSequence = Environment.GetEnvironmentVariable("GITNEXUS_STUB_OUTPUT_SEQUENCE");
        var mutationPath = Environment.GetEnvironmentVariable("GITNEXUS_STUB_FORCE_MUTATION_PATH");
        var sleepSequence = Environment.GetEnvironmentVariable("GITNEXUS_STUB_SLEEP_SEQUENCE");
        if (!String.IsNullOrEmpty(sequence) && !String.IsNullOrEmpty(argumentLog)) {
            var values = sequence.Split(',');
            var call = Math.Max(0, File.ReadAllLines(argumentLog).Length - 1);
            exitCodeText = values[Math.Min(call, values.Length - 1)];
            if (!String.IsNullOrEmpty(outputSequence)) {
                var outputs = outputSequence.Split('|');
                Console.WriteLine(outputs[Math.Min(call, outputs.Length - 1)]);
            }
        }
        if (String.IsNullOrEmpty(sleepSequence) && args.Length > 2 && File.Exists(Path.Combine(args[2], ".gitnexus", "stub-sleep-enabled"))) { sleepSequence = "600,0"; }
        if (!String.IsNullOrEmpty(sleepSequence) && !String.IsNullOrEmpty(argumentLog)) {
            var values = sleepSequence.Split(',');
            var call = Math.Max(0, File.ReadAllLines(argumentLog).Length - 1);
            int delay;
            if (Int32.TryParse(values[Math.Min(call, values.Length - 1)], out delay) && delay > 0) {
                Thread.Sleep(delay);
            }
        }
        if (!String.IsNullOrEmpty(mutationPath) && Array.IndexOf(args, "--force") >= 0) {
            File.WriteAllText(mutationPath, "force-rebuild-mutated-index");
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
        [string]$StubExitSequence = $null,
        [string]$StubOutputSequence = $null,
        [bool]$MutateIndexDuringForce = $false,
        [int]$LockWaitSeconds = 1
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
    $indexDatabase = Join-Path $gitnexusRoot "lbug"
    $heldLock = $null

    try {
        New-Item -ItemType Directory -Force -Path $scriptsRoot, $nodeRoot, (Split-Path $cli -Parent), $gitnexusRoot | Out-Null
        & $git init $repoRoot | Out-Null
        & $git -C $repoRoot config user.name "GitNexus test"
        & $git -C $repoRoot config user.email "gitnexus-test@example.invalid"
        Set-Content -LiteralPath (Join-Path $repoRoot "README.md") -Value "fixture" -NoNewline
        & $git -C $repoRoot add README.md
        & $git -C $repoRoot commit -m fixture | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to create fixture commit." }
        Copy-Item $wrapperSource (Join-Path $scriptsRoot "gitnexus_reindex.ps1")
        Copy-Item $resolverSource (Join-Path $scriptsRoot "git_resolver.ps1")
        Copy-Item $stubNodeBinary (Join-Path $nodeRoot "node.exe")
        Set-Content -LiteralPath $cli -Value "// GitNexus stub entrypoint" -Encoding ascii
        Set-Content -LiteralPath $indexDatabase -Value "known-good-index" -NoNewline
        Set-Content -LiteralPath (Join-Path $gitnexusRoot "gitnexus.json") -Value '{"lastCommit":"known-good"}' -NoNewline
        New-Item -ItemType Directory -Force -Path (Join-Path $gitnexusRoot "parse-cache") | Out-Null
        Set-Content -LiteralPath (Join-Path $gitnexusRoot "parse-cache\cache.txt") -Value "known-good-cache" -NoNewline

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
        $oldOutputSequence = $env:GITNEXUS_STUB_OUTPUT_SEQUENCE
        $oldMutationPath = $env:GITNEXUS_STUB_FORCE_MUTATION_PATH
        $oldErrorActionPreference = $ErrorActionPreference
        try {
            $env:GITNEXUS_STUB_ARGUMENT_LOG = $argumentLog
            $env:GITNEXUS_STUB_EXIT_CODE = $StubExitCode
            $env:GITNEXUS_STUB_STDERR = "1"
            $env:GITNEXUS_STUB_EXIT_SEQUENCE = $StubExitSequence
            $env:GITNEXUS_STUB_OUTPUT_SEQUENCE = $StubOutputSequence
            $env:GITNEXUS_STUB_FORCE_MUTATION_PATH = if ($MutateIndexDuringForce) { $indexDatabase } else { $null }
            $ErrorActionPreference = "Continue"
            $wrapperArguments = @()
            if ($Force) {
                $wrapperArguments += "-Force"
            }
            $wrapperArguments += @("-LockWaitSeconds", $LockWaitSeconds, "-LockRetryMilliseconds", 25)
            $output = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "gitnexus_reindex.ps1") @wrapperArguments 2>&1 | Out-String)
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $oldErrorActionPreference
            $env:GITNEXUS_STUB_ARGUMENT_LOG = $oldArgumentLog
            $env:GITNEXUS_STUB_EXIT_CODE = $oldExitCode
            $env:GITNEXUS_STUB_STDERR = $oldStderr
            $env:GITNEXUS_STUB_EXIT_SEQUENCE = $oldSequence
            $env:GITNEXUS_STUB_OUTPUT_SEQUENCE = $oldOutputSequence
            $env:GITNEXUS_STUB_FORCE_MUTATION_PATH = $oldMutationPath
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
            IndexContent = if (Test-Path $indexDatabase) { Get-Content -Raw $indexDatabase } else { $null }
            BackupPaths = if (Test-Path (Join-Path $gitnexusRoot "backups")) { @((Get-ChildItem -LiteralPath (Join-Path $gitnexusRoot "backups") -Directory).FullName) } else { @() }
            SnapshotHasDatabase = if (Test-Path (Join-Path $gitnexusRoot "backups")) { @(Get-ChildItem -LiteralPath (Join-Path $gitnexusRoot "backups") -Directory | Where-Object { Test-Path (Join-Path $_.FullName "lbug") }).Count -gt 0 } else { $false }
            SnapshotHasMetadata = if (Test-Path (Join-Path $gitnexusRoot "backups")) { @(Get-ChildItem -LiteralPath (Join-Path $gitnexusRoot "backups") -Directory | Where-Object { Test-Path (Join-Path $_.FullName "gitnexus.json") }).Count -gt 0 } else { $false }
            SnapshotHasCache = if (Test-Path (Join-Path $gitnexusRoot "backups")) { @(Get-ChildItem -LiteralPath (Join-Path $gitnexusRoot "backups") -Directory | Where-Object { Test-Path (Join-Path $_.FullName "parse-cache\cache.txt") }).Count -gt 0 } else { $false }
            SnapshotHasFailedRebuild = if (Test-Path (Join-Path $gitnexusRoot "backups")) { @(Get-ChildItem -LiteralPath (Join-Path $gitnexusRoot "backups") -Directory | Where-Object { Test-Path (Join-Path $_.FullName "failed-rebuild\lbug") }).Count -gt 0 } else { $false }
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

function Invoke-ConcurrentReindexCase {
    $caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-reindex-concurrent-$([guid]::NewGuid())"
    $workspaceRoot = Join-Path $caseRoot "workspace"
    $repoRoot = Join-Path $workspaceRoot "QuantDinger\.worktrees\feature"
    $scriptsRoot = Join-Path $repoRoot "scripts"
    $nodeRoot = Join-Path $workspaceRoot ".tools\node-v22.23.1-win-x64"
    $cli = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
    $gitnexusRoot = Join-Path $repoRoot ".gitnexus"
    $argumentLog = Join-Path $gitnexusRoot "stub-arguments.log"
    $firstOutput = Join-Path $caseRoot "first.out"
    $firstError = Join-Path $caseRoot "first.err"
    $secondOutput = Join-Path $caseRoot "second.out"
    $secondError = Join-Path $caseRoot "second.err"
    $first = $null
    $second = $null
    $oldArgumentLog = $env:GITNEXUS_STUB_ARGUMENT_LOG
    $oldSleepSequence = $env:GITNEXUS_STUB_SLEEP_SEQUENCE
    try {
        New-Item -ItemType Directory -Force -Path $scriptsRoot, $nodeRoot, (Split-Path $cli -Parent), $gitnexusRoot | Out-Null
        & $git init $repoRoot | Out-Null
        & $git -C $repoRoot config user.name "GitNexus test"
        & $git -C $repoRoot config user.email "gitnexus-test@example.invalid"
        Set-Content -LiteralPath (Join-Path $repoRoot "README.md") -Value "fixture" -NoNewline
        & $git -C $repoRoot add README.md
        & $git -C $repoRoot commit -m fixture | Out-Null
        Copy-Item $wrapperSource (Join-Path $scriptsRoot "gitnexus_reindex.ps1")
        Copy-Item $resolverSource (Join-Path $scriptsRoot "git_resolver.ps1")
        Copy-Item $stubNodeBinary (Join-Path $nodeRoot "node.exe")
        Set-Content -LiteralPath $cli -Value "// GitNexus stub entrypoint" -Encoding ascii
        New-Item -ItemType File -Force -Path (Join-Path $gitnexusRoot "stub-sleep-enabled") | Out-Null
        $env:GITNEXUS_STUB_ARGUMENT_LOG = $argumentLog
        $env:GITNEXUS_STUB_SLEEP_SEQUENCE = "600,0"
        $arguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $scriptsRoot "gitnexus_reindex.ps1"), "-LockWaitSeconds", "3", "-LockRetryMilliseconds", "25")
        $argumentText = $arguments -join " "
        $startWorker = {
            param([string]$OutputPath)
            $info = New-Object System.Diagnostics.ProcessStartInfo
            $info.FileName = $powershell
            $info.Arguments = $argumentText
            $info.UseShellExecute = $false
            $info.RedirectStandardOutput = $true
            $info.RedirectStandardError = $true
            $info.CreateNoWindow = $true
            $process = New-Object System.Diagnostics.Process
            $process.StartInfo = $info
            [void]$process.Start()
            return $process
        }
        $first = & $startWorker $firstOutput
        $deadline = (Get-Date).AddSeconds(8)
        while (-not (Test-Path $argumentLog) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 20 }
        if (-not (Test-Path $argumentLog)) {
            $first.WaitForExit()
            throw "first concurrent call did not acquire the lock: $($first.StandardOutput.ReadToEnd()) $($first.StandardError.ReadToEnd()) files=$((Get-ChildItem -Force $gitnexusRoot | Select-Object -ExpandProperty Name) -join ',')"
        }
        $second = & $startWorker $secondOutput
        $first.WaitForExit()
        $second.WaitForExit()
        $firstExitCode = $first.ExitCode
        $secondExitCode = $second.ExitCode
        $firstText = $first.StandardOutput.ReadToEnd() + $first.StandardError.ReadToEnd()
        $secondText = $second.StandardOutput.ReadToEnd() + $second.StandardError.ReadToEnd()
        [pscustomobject]@{
            FirstExitCode = $firstExitCode
            SecondExitCode = $secondExitCode
            NodeCalls = @(Get-Content -LiteralPath $argumentLog)
            Head = (& $git -C $repoRoot rev-parse HEAD | Out-String).Trim()
            FirstOutput = $firstText
            SecondOutput = $secondText
        }
    }
    finally {
        $env:GITNEXUS_STUB_ARGUMENT_LOG = $oldArgumentLog
        $env:GITNEXUS_STUB_SLEEP_SEQUENCE = $oldSleepSequence
        Remove-Item -LiteralPath $caseRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

try {
    $normal = Invoke-ReindexCase
    Assert-True ($normal.ExitCode -eq 0) "normal reindex should succeed: $($normal.Output)"
    Assert-True ($normal.NodeCalls.Count -eq 1) "normal reindex should invoke node exactly once"
    Assert-True (@($normal.NodeCalls)[0] -match 'analyze\|.*--skip-agents-md\|--skip-skills$') "normal arguments were incorrect: $($normal.NodeCalls -join ', ')"

    $ordinaryFailure = Invoke-ReindexCase -StubExitSequence "7,0" -StubOutputSequence "ordinary incremental failure|success"
    Assert-True ($ordinaryFailure.ExitCode -ne 0) "ordinary incremental failure must not force a rebuild"
    Assert-True ($ordinaryFailure.NodeCalls.Count -eq 1) "ordinary incremental failure must invoke node once"
    Assert-True ($ordinaryFailure.BackupPaths.Count -eq 0) "ordinary incremental failure must not create a recovery snapshot"
    Assert-True ($ordinaryFailure.IndexContent -eq "known-good-index") "ordinary incremental failure must preserve the old index"

    $knownFtsFailure = "FTS index 'file_fts' is inconsistent: document for node offset 693 is missing during delete. Drop and recreate the FTS index."
    $knownRecovery = Invoke-ReindexCase -StubExitSequence "7,0" -StubOutputSequence "$knownFtsFailure|rebuild succeeded"
    Assert-True ($knownRecovery.ExitCode -eq 0) "known GitNexus FTS incremental failure should recover: $($knownRecovery.Output)"
    Assert-True ($knownRecovery.NodeCalls.Count -eq 2) "known FTS recovery must invoke node exactly twice"
    Assert-True (@($knownRecovery.NodeCalls)[0] -notmatch '--force') "known FTS recovery must start incrementally"
    Assert-True (@($knownRecovery.NodeCalls)[1] -match '--force$') "known FTS recovery must force only its second call"
    Assert-True ($knownRecovery.BackupPaths.Count -eq 1) "known FTS recovery must retain one snapshot"
    Assert-True $knownRecovery.SnapshotHasDatabase "snapshot must contain the old index database"
    Assert-True $knownRecovery.SnapshotHasMetadata "snapshot must contain old metadata"
    Assert-True $knownRecovery.SnapshotHasCache "snapshot must contain parser cache"

    $forceFailure = Invoke-ReindexCase -StubExitSequence "7,7" -StubOutputSequence "$knownFtsFailure|force rebuild failed" -MutateIndexDuringForce $true
    Assert-True ($forceFailure.ExitCode -ne 0) "failed forced recovery must remain non-zero"
    Assert-True ($forceFailure.NodeCalls.Count -eq 2) "failed known recovery must attempt exactly one forced rebuild"
    Assert-True ($forceFailure.BackupPaths.Count -eq 1) "failed known recovery must retain its snapshot"
    Assert-True ($forceFailure.IndexContent -eq "known-good-index") "failed forced recovery must restore the old index"
    Assert-True $forceFailure.SnapshotHasFailedRebuild "failed forced recovery must retain the failed rebuild state"

    $forcedFailure = Invoke-ReindexCase -Force $true -StubExitSequence "7" -MutateIndexDuringForce $true
    Assert-True ($forcedFailure.ExitCode -ne 0) "explicit forced failure must remain non-zero"
    Assert-True ($forcedFailure.NodeCalls.Count -eq 1) "-Force failure must not retry"
    Assert-True ($forcedFailure.BackupPaths.Count -eq 1) "explicit force must preserve a snapshot before rebuilding"
    Assert-True ($forcedFailure.IndexContent -eq "known-good-index") "explicit forced failure must restore the old index"
    Assert-True $forcedFailure.SnapshotHasFailedRebuild "explicit forced failure must retain the failed rebuild state"
    Assert-True $forcedFailure.LockReleased "explicit forced failure must release the lock"

    $lockContention = Invoke-ReindexCase -HoldLock $true
    Assert-True ($lockContention.ExitCode -ne 0) "lock contention must time out non-zero: $($lockContention.Output)"
    Assert-True ($lockContention.NodeCalls.Count -eq 0) "timed-out lock contention must not invoke the CLI"
    $concurrent = Invoke-ConcurrentReindexCase
    Assert-True ($concurrent.FirstExitCode -eq 0) "first concurrent reindex failed: $($concurrent.FirstOutput)"
    Assert-True ($concurrent.SecondExitCode -eq 0) "second concurrent reindex did not wait for the lock: $($concurrent.SecondOutput)"
    Assert-True ($concurrent.NodeCalls.Count -eq 2) "both concurrent calls must eventually invoke GitNexus"
    Assert-True ($concurrent.FirstOutput -match [regex]::Escape($concurrent.Head)) "first concurrent call did not reindex the fixture HEAD"
    Assert-True ($concurrent.SecondOutput -match [regex]::Escape($concurrent.Head)) "second concurrent call did not reindex the latest fixture HEAD"
    $logFailure = Invoke-ReindexCase -LogTargetIsDirectory $true
    Assert-True ($logFailure.ExitCode -ne 0) "unwritable log target should fail the wrapper"
    Assert-True $logFailure.LockReleased "log failure must release the lock"

    Write-Output "GitNexus reindex integration tests passed."
}
finally {
    Remove-Item -LiteralPath $stubNodeBinary -Force -ErrorAction SilentlyContinue
}
