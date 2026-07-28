$ErrorActionPreference = "Stop"

$installerSource = Join-Path $PSScriptRoot "install_gitnexus.ps1"
$powershell = (Get-Command powershell.exe -ErrorAction Stop).Source
$stubNodeBinary = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-stub-node-$PID.exe"

Add-Type -TypeDefinition @'
using System;
public class GitNexusStubNode {
    public static int Main(string[] args) {
        Console.WriteLine("1.6.9");
        return 0;
    }
}
'@ -OutputAssembly $stubNodeBinary -OutputType ConsoleApplication

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-InstallerCase {
    param(
        [bool]$CreateNpm = $true,
        [int]$NpmExitCode = 0,
        [string[]]$InstallerArguments = @()
    )

    $caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-installer-test-$([guid]::NewGuid())"
    $workspaceRoot = Join-Path $caseRoot "workspace"
    $repoRoot = Join-Path $workspaceRoot "QuantDinger\.worktrees\feature"
    $scriptsRoot = Join-Path $repoRoot "scripts"
    $nodeRoot = Join-Path $workspaceRoot ".tools\node-v22.23.1-win-x64"
    $npmLog = Join-Path $caseRoot "npm-arguments.txt"

    try {
        New-Item -ItemType Directory -Force -Path $scriptsRoot, $nodeRoot | Out-Null
        Copy-Item $installerSource (Join-Path $scriptsRoot "install_gitnexus.ps1")
        Copy-Item $stubNodeBinary (Join-Path $nodeRoot "node.exe")

        if ($CreateNpm) {
            @'
@echo off
> "%GITNEXUS_STUB_NPM_LOG%" echo %*
exit /b %GITNEXUS_STUB_NPM_EXIT%
'@ | Set-Content -LiteralPath (Join-Path $nodeRoot "npm.cmd") -Encoding ascii
        }

        $oldLog = $env:GITNEXUS_STUB_NPM_LOG
        $oldExit = $env:GITNEXUS_STUB_NPM_EXIT
        $oldErrorActionPreference = $ErrorActionPreference
        try {
            $env:GITNEXUS_STUB_NPM_LOG = $npmLog
            $env:GITNEXUS_STUB_NPM_EXIT = $NpmExitCode
            $ErrorActionPreference = "Continue"
            $output = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "install_gitnexus.ps1") @InstallerArguments 2>&1 | Out-String)
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $oldErrorActionPreference
            $env:GITNEXUS_STUB_NPM_LOG = $oldLog
            $env:GITNEXUS_STUB_NPM_EXIT = $oldExit
        }

        [pscustomobject]@{
            ExitCode = $exitCode
            Output = $output
            NpmArguments = if (Test-Path $npmLog) { (Get-Content -Raw $npmLog).Trim() } else { $null }
            PrefixExists = Test-Path (Join-Path $repoRoot ".local_tools\gitnexus")
            ExpectedNpmArguments = "install --prefix $(Join-Path $repoRoot '.local_tools\gitnexus') --no-package-lock --save-exact gitnexus@1.6.9"
        }
    }
    finally {
        $tempRoot = [System.IO.Path]::GetTempPath().TrimEnd('\\')
        if (-not $caseRoot.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove non-temporary test path: $caseRoot"
        }
        Remove-Item -LiteralPath $caseRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

try {
    $success = Invoke-InstallerCase
    Assert-True ($success.ExitCode -eq 0) "linked-worktree ancestor lookup should succeed: $($success.Output)"
    Assert-True ($success.NpmArguments -eq $success.ExpectedNpmArguments) "npm arguments were not the exact pinned local install command: $($success.NpmArguments)"
    Assert-True ($success.Output -match "1\.6\.9") "stub node version verification did not run: $($success.Output)"

    $missingNpm = Invoke-InstallerCase -CreateNpm $false
    Assert-True ($missingNpm.ExitCode -ne 0) "missing npm.cmd should fail"
    Assert-True ($missingNpm.Output -match "Workspace npm runtime not found") "missing npm failure should be clear: $($missingNpm.Output)"
    Assert-True (-not $missingNpm.PrefixExists) "missing npm.cmd must fail before creating the local prefix"

    $npmFailure = Invoke-InstallerCase -NpmExitCode 7
    Assert-True ($npmFailure.ExitCode -ne 0) "non-zero npm install should fail"
    Assert-True ($npmFailure.Output -match "GitNexus installation failed") "npm failure should use the declared error: $($npmFailure.Output)"

    $override = Invoke-InstallerCase -InstallerArguments @("-Version", "2.0.0")
    Assert-True ($override.ExitCode -ne 0) "version override must be rejected"
    Assert-True ($null -eq $override.NpmArguments) "version override must fail before npm executes"

    Write-Output "GitNexus installer integration tests passed."
}
finally {
    Remove-Item -LiteralPath $stubNodeBinary -Force -ErrorAction SilentlyContinue
}
