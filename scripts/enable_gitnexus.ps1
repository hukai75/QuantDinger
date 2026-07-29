$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
. (Join-Path $PSScriptRoot "git_resolver.ps1")
$git = Resolve-GitExecutable
Add-GitDirectoryToPath -GitExecutable $git

$hooksPathLines = @(& $git -C $repoRoot config --show-origin --show-scope --get-all core.hooksPath 2>$null)
$hooksPathExitCode = $LASTEXITCODE
if ($hooksPathExitCode -eq 1) {
    $hooksPathLines = @()
}
elseif ($hooksPathExitCode -ne 0) {
    throw "Failed to inspect all configured core.hooksPath values."
}

$hooksPathEntries = @()
foreach ($line in $hooksPathLines) {
    $parts = $line -split "`t", 3
    if ($parts.Count -ne 3) {
        throw "Failed to parse core.hooksPath origin information."
    }
    $hooksPathEntries += [pscustomobject]@{
        Scope = $parts[0]
        Origin = $parts[1]
        Value = $parts[2]
    }
}
$nonEmptyHooksPathEntries = @($hooksPathEntries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Value) })
$isCurrentWorktreeGitNexusState = $nonEmptyHooksPathEntries.Count -eq 1 -and
    $nonEmptyHooksPathEntries[0].Scope -eq "worktree" -and
    $nonEmptyHooksPathEntries[0].Value -eq ".githooks"
if ($nonEmptyHooksPathEntries.Count -gt 0 -and -not $isCurrentWorktreeGitNexusState) {
    $origins = ($nonEmptyHooksPathEntries | ForEach-Object { "$($_.Scope) $($_.Origin) '$($_.Value)'" }) -join "; "
    throw "Refusing to replace configured core.hooksPath from $origins. Only the active worktree's existing '.githooks' value is supported."
}
$sharedHooksPath = (& $git -C $repoRoot config --local --get core.hooksPath 2>$null | Out-String).Trim()
$sharedHooksExitCode = $LASTEXITCODE
if ($sharedHooksExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($sharedHooksPath)) {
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
$defaultHooksDirectory = Join-Path $commonGitDirectory "hooks"
$defaultUserHooks = if (Test-Path $defaultHooksDirectory) {
    @(Get-ChildItem -LiteralPath $defaultHooksDirectory -Force -File | Where-Object { $_.Name -notlike "*.sample" })
}
else {
    @()
}
if ($defaultUserHooks.Count -gt 0) {
    $hookNames = ($defaultUserHooks.Name | Sort-Object) -join ", "
    throw "Refusing to replace default Git hooks ($hookNames). Move or explicitly chain them before enabling GitNexus."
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
