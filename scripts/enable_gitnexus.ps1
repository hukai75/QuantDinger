$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$gitCommand = Get-Command git.exe -ErrorAction SilentlyContinue
if (-not $gitCommand) {
    $gitCommand = Get-Command git -ErrorAction SilentlyContinue
}
if (-not $gitCommand) {
    throw "Git executable was not found on PATH."
}
$git = $gitCommand.Source

$sharedHooksPath = (& $git -C $repoRoot config --local --get core.hooksPath 2>$null | Out-String).Trim()
$sharedHooksExitCode = $LASTEXITCODE
if ($sharedHooksExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($sharedHooksPath) -and $sharedHooksPath -ne ".githooks") {
    throw "Refusing to replace the shared repository core.hooksPath '$sharedHooksPath'."
}
if ($sharedHooksExitCode -ne 0 -and $sharedHooksExitCode -ne 1) {
    throw "Failed to read the shared repository hooks path."
}

$commonGitDirectory = (& $git -C $repoRoot rev-parse --git-common-dir | Out-String).Trim()
if ($LASTEXITCODE -ne 0) {
    throw "Failed to resolve the shared Git directory."
}
if (-not [System.IO.Path]::IsPathRooted($commonGitDirectory)) {
    $commonGitDirectory = [System.IO.Path]::GetFullPath((Join-Path $repoRoot $commonGitDirectory))
}
$mainWorktreeConfig = Join-Path $commonGitDirectory "config.worktree"

function Move-SharedMainWorktreeSetting {
    param([string]$Name)

    $sharedValue = (& $git -C $repoRoot config --local --get $Name 2>$null | Out-String).Trim()
    $sharedValueExitCode = $LASTEXITCODE
    if ($sharedValueExitCode -eq 1) {
        return
    }
    if ($sharedValueExitCode -ne 0) {
        throw "Failed to read shared $Name configuration."
    }

    $mainValue = (& $git config --file $mainWorktreeConfig --get $Name 2>$null | Out-String).Trim()
    $mainValueExitCode = $LASTEXITCODE
    if ($mainValueExitCode -eq 0 -and $mainValue -ne $sharedValue) {
        throw "Refusing to replace main worktree $Name value '$mainValue'."
    }
    if ($mainValueExitCode -ne 0 -and $mainValueExitCode -ne 1) {
        throw "Failed to read main worktree $Name configuration."
    }
    if ($mainValueExitCode -eq 1) {
        & $git config --file $mainWorktreeConfig $Name $sharedValue
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to migrate $Name to the main worktree configuration."
        }
    }

    & $git -C $repoRoot config --local --unset-all $Name
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to remove shared $Name configuration after migration."
    }
}

& $git -C $repoRoot config --local extensions.worktreeConfig true
if ($LASTEXITCODE -ne 0) {
    throw "Failed to enable worktree-local Git configuration."
}
Move-SharedMainWorktreeSetting "core.bare"
Move-SharedMainWorktreeSetting "core.worktree"

if ($sharedHooksExitCode -eq 0) {
    & $git -C $repoRoot config --local --unset-all core.hooksPath
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to remove the shared GitNexus hooks path."
    }
}

$cli = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
if (-not (Test-Path $cli)) {
    & (Join-Path $PSScriptRoot "install_gitnexus.ps1")
    if ($LASTEXITCODE -ne 0) {
        throw "GitNexus installation failed."
    }
}

$gitnexusRoot = Join-Path $repoRoot ".gitnexus"
if (-not (Test-Path $gitnexusRoot)) {
    & (Join-Path $PSScriptRoot "gitnexus_reindex.ps1") -Force
    if ($LASTEXITCODE -ne 0) {
        throw "Initial GitNexus index failed."
    }
}

$worktreeHooksPath = (& $git -C $repoRoot config --worktree --get core.hooksPath 2>$null | Out-String).Trim()
$worktreeHooksExitCode = $LASTEXITCODE
if ($worktreeHooksExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($worktreeHooksPath) -and $worktreeHooksPath -ne ".githooks") {
    throw "Refusing to replace the active worktree core.hooksPath '$worktreeHooksPath'."
}
if ($worktreeHooksExitCode -ne 0 -and $worktreeHooksExitCode -ne 1) {
    throw "Failed to read the active worktree hooks path."
}

if ($worktreeHooksExitCode -eq 0 -and [string]::IsNullOrWhiteSpace($worktreeHooksPath)) {
    & $git -C $repoRoot config --worktree --unset-all core.hooksPath
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to clear the empty active worktree hooks path."
    }
}
& $git -C $repoRoot config --worktree core.hooksPath .githooks
if ($LASTEXITCODE -ne 0) {
    throw "Failed to set worktree-local Git hooks path."
}

$hooksPath = (& $git -C $repoRoot config --worktree --get core.hooksPath | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $hooksPath -ne ".githooks") {
    throw "Git worktree hooks path verification failed."
}

Write-Output "GitNexus worktree hooks path: $hooksPath"
