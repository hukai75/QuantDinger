$ErrorActionPreference = "Stop"

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$enableSource = Join-Path $PSScriptRoot "enable_gitnexus.ps1"
$resolverSource = Join-Path $PSScriptRoot "git_resolver.ps1"
$hookSource = Join-Path (Split-Path $PSScriptRoot -Parent) ".githooks\post-commit"
$git = "C:\Program Files\Git\cmd\git.exe"
if (-not (Test-Path $git)) { throw "Git fallback fixture requires standard Git for Windows." }
$powershell = (Get-Command powershell.exe -ErrorAction Stop).Source
$caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) "gitnexus-enable-test-$([guid]::NewGuid())"
$mainRoot = Join-Path $caseRoot "main"
$featureRoot = Join-Path $caseRoot "feature"

function Invoke-Git {
    param([string[]]$Arguments)

    & $git @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Arguments -join ' ') failed with exit code $LASTEXITCODE"
    }
}

function Invoke-InheritedHooksPathRefusalCase {
    param([ValidateSet("global", "command")][string]$Source)

    $root = Join-Path $caseRoot "inherited-$Source"
    $log = Join-Path $root "external-hook.log"
    $scripts = Join-Path $root "scripts"
    $hooks = Join-Path $root ".githooks"
    $cliFixture = Join-Path $root ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
    $externalHooks = Join-Path $root "external-hooks"
    $globalConfig = Join-Path $root "isolated-global.gitconfig"
    $previousGlobal = $env:GIT_CONFIG_GLOBAL
    $previousNoSystem = $env:GIT_CONFIG_NOSYSTEM
    $previousConfigCount = $env:GIT_CONFIG_COUNT
    $previousConfigKey = $env:GIT_CONFIG_KEY_0
    $previousConfigValue = $env:GIT_CONFIG_VALUE_0

    try {
        New-Item -ItemType Directory -Force -Path $root, $scripts, $hooks, (Split-Path $cliFixture -Parent), (Join-Path $root ".gitnexus"), $externalHooks | Out-Null
        Invoke-Git @("init", $root)
        Invoke-Git @("-C", $root, "config", "user.name", "GitNexus inherited hooks test")
        Invoke-Git @("-C", $root, "config", "user.email", "gitnexus-inherited@example.invalid")
        Copy-Item $enableSource (Join-Path $scripts "enable_gitnexus.ps1")
        Copy-Item $resolverSource (Join-Path $scripts "git_resolver.ps1")
        New-Item -ItemType File -Force -Path $cliFixture | Out-Null
        Set-Content -LiteralPath (Join-Path $externalHooks "post-commit") -Value @('#!/bin/sh', 'echo external >> "$GITNEXUS_INHERITED_HOOK_LOG"') -Encoding ascii

        $env:GIT_CONFIG_NOSYSTEM = "1"
        $env:GITNEXUS_INHERITED_HOOK_LOG = $log
        if ($Source -eq "global") {
            $env:GIT_CONFIG_GLOBAL = $globalConfig
            Remove-Item Env:GIT_CONFIG_COUNT -ErrorAction SilentlyContinue
            Remove-Item Env:GIT_CONFIG_KEY_0 -ErrorAction SilentlyContinue
            Remove-Item Env:GIT_CONFIG_VALUE_0 -ErrorAction SilentlyContinue
            Invoke-Git @("config", "--file", $globalConfig, "core.hooksPath", $externalHooks)
        }
        else {
            Remove-Item Env:GIT_CONFIG_GLOBAL -ErrorAction SilentlyContinue
            $env:GIT_CONFIG_COUNT = "1"
            $env:GIT_CONFIG_KEY_0 = "core.hooksPath"
            $env:GIT_CONFIG_VALUE_0 = $externalHooks
        }

        Set-Content -LiteralPath (Join-Path $root "before.txt") -Value "before" -NoNewline
        Invoke-Git @("-C", $root, "add", "before.txt")
        Invoke-Git @("-C", $root, "commit", "-m", "external hook before enable")
        Assert-True (Test-Path $log) "$Source post-commit hook did not run before activation."

        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $activationOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts "enable_gitnexus.ps1") 2>&1 | Out-String)
            $activationExitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        if ($activationExitCode -eq 0) {
            throw "Activation silently accepted a $Source core.hooksPath: $activationOutput"
        }
        $worktreePath = (& $git -C $root config --worktree --get core.hooksPath 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($worktreePath)) {
            throw "Failed $Source activation changed worktree core.hooksPath to '$worktreePath'."
        }
        $entries = @(& $git -C $root config --show-origin --show-scope --get-all core.hooksPath 2>$null)
        Assert-True (@($entries | Where-Object { $_ -like "$Source`t*" }).Count -eq 1) "Did not preserve the $Source hooksPath origin after refusal."

        Set-Content -LiteralPath (Join-Path $root "after.txt") -Value "after" -NoNewline
        Invoke-Git @("-C", $root, "add", "after.txt")
        Invoke-Git @("-C", $root, "commit", "-m", "external hook after refusal")
        $runs = @(Get-Content -LiteralPath $log)
        if ($runs.Count -ne 2) { throw "$Source post-commit hook did not run for both real commits." }
    }
    finally {
        if ($null -eq $previousGlobal) { Remove-Item Env:GIT_CONFIG_GLOBAL -ErrorAction SilentlyContinue } else { $env:GIT_CONFIG_GLOBAL = $previousGlobal }
        if ($null -eq $previousNoSystem) { Remove-Item Env:GIT_CONFIG_NOSYSTEM -ErrorAction SilentlyContinue } else { $env:GIT_CONFIG_NOSYSTEM = $previousNoSystem }
        if ($null -eq $previousConfigCount) { Remove-Item Env:GIT_CONFIG_COUNT -ErrorAction SilentlyContinue } else { $env:GIT_CONFIG_COUNT = $previousConfigCount }
        if ($null -eq $previousConfigKey) { Remove-Item Env:GIT_CONFIG_KEY_0 -ErrorAction SilentlyContinue } else { $env:GIT_CONFIG_KEY_0 = $previousConfigKey }
        if ($null -eq $previousConfigValue) { Remove-Item Env:GIT_CONFIG_VALUE_0 -ErrorAction SilentlyContinue } else { $env:GIT_CONFIG_VALUE_0 = $previousConfigValue }
    }
}

try {
    Invoke-InheritedHooksPathRefusalCase -Source global
    Invoke-InheritedHooksPathRefusalCase -Source command
    New-Item -ItemType Directory -Force -Path $mainRoot | Out-Null
    Invoke-Git @("init", $mainRoot)
    Invoke-Git @("-C", $mainRoot, "config", "user.name", "GitNexus test")
    Invoke-Git @("-C", $mainRoot, "config", "user.email", "gitnexus-test@example.invalid")
    Set-Content -LiteralPath (Join-Path $mainRoot "README.md") -Value "fixture" -NoNewline
    Invoke-Git @("-C", $mainRoot, "add", "README.md")
    Invoke-Git @("-C", $mainRoot, "commit", "-m", "fixture")
    Invoke-Git @("-C", $mainRoot, "worktree", "add", "-b", "feature", $featureRoot)

    $scriptsRoot = Join-Path $featureRoot "scripts"
    $hooksRoot = Join-Path $featureRoot ".githooks"
    $cli = Join-Path $featureRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
    New-Item -ItemType Directory -Force -Path $scriptsRoot, $hooksRoot, (Split-Path $cli -Parent), (Join-Path $featureRoot ".gitnexus") | Out-Null
    Copy-Item $enableSource (Join-Path $scriptsRoot "enable_gitnexus.ps1")
    Copy-Item $resolverSource (Join-Path $scriptsRoot "git_resolver.ps1")
    Copy-Item $hookSource (Join-Path $hooksRoot "post-commit")
    New-Item -ItemType File -Force -Path $cli | Out-Null
    $stub = @(
        'param()',
        'Add-Content -LiteralPath $env:GITNEXUS_HOOK_TEST_LOG -Value "invoked:$env:GITNEXUS_HOOK_TEST_EXIT"',
        'exit [int]$env:GITNEXUS_HOOK_TEST_EXIT'
    )
    Set-Content -LiteralPath (Join-Path $scriptsRoot "gitnexus_reindex.ps1") -Value $stub

    $commonGitDirectory = (& $git -C $featureRoot rev-parse --git-common-dir | Out-String).Trim()
    if (-not [System.IO.Path]::IsPathRooted($commonGitDirectory)) { $commonGitDirectory = [System.IO.Path]::GetFullPath((Join-Path $featureRoot $commonGitDirectory)) }
    $defaultHooksRoot = Join-Path $commonGitDirectory "hooks"
    $defaultHook = Join-Path $defaultHooksRoot "post-commit"
    $env:GITNEXUS_DEFAULT_HOOK_LOG = Join-Path $caseRoot "default-hook.log"
    New-Item -ItemType Directory -Force -Path $defaultHooksRoot | Out-Null
    Set-Content -LiteralPath $defaultHook -Value @('#!/bin/sh', 'echo default >> "$GITNEXUS_DEFAULT_HOOK_LOG"') -Encoding ascii

    Set-Content -LiteralPath (Join-Path $featureRoot "before-enable.txt") -Value "before" -NoNewline
    Invoke-Git @("-C", $featureRoot, "add", "before-enable.txt")
    Invoke-Git @("-C", $featureRoot, "commit", "-m", "default hook before enable")
    Assert-True (Test-Path $env:GITNEXUS_DEFAULT_HOOK_LOG) "default post-commit hook did not run before activation"

    $originalPath = $env:Path
    $env:Path = ($env:Path -split ';' | Where-Object { $_ -notmatch 'Git\\cmd|Git\\bin' }) -join ';'
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $activationOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
        $activationExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $env:Path = $originalPath
    if ($activationExitCode -eq 0) {
        throw "Activation silently disabled the default user post-commit hook: $activationOutput"
    }
    $configuredHooksPath = (& $git -C $featureRoot config --get core.hooksPath 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($configuredHooksPath)) {
        throw "Failed activation changed core.hooksPath to '$configuredHooksPath'."
    }

    Set-Content -LiteralPath (Join-Path $featureRoot "after-refusal.txt") -Value "after" -NoNewline
    Invoke-Git @("-C", $featureRoot, "add", "after-refusal.txt")
    Invoke-Git @("-C", $featureRoot, "commit", "-m", "default hook after refusal")
    $defaultHookRuns = @(Get-Content -LiteralPath $env:GITNEXUS_DEFAULT_HOOK_LOG)
    if ($defaultHookRuns.Count -ne 2) { throw "default post-commit hook did not run for both real commits." }

    Remove-Item -LiteralPath $defaultHook -Force
    $activationOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
        throw "Activation failed after the default hook was removed: $activationOutput"
    }

    $featureHooksPath = (& $git -C $featureRoot config --get core.hooksPath).Trim()
    if ($LASTEXITCODE -ne 0 -or $featureHooksPath -ne ".githooks") {
        throw "Feature worktree hooks path was '$featureHooksPath', not '.githooks'."
    }
    $mainHooksPath = & $git -C $mainRoot config --get core.hooksPath
    if ($LASTEXITCODE -eq 0) {
        throw "Activation changed main worktree hooks path to '$($mainHooksPath.Trim())'."
    }
    $mainBare = (& $git -C $mainRoot config --get core.bare).Trim()
    if ($LASTEXITCODE -ne 0 -or $mainBare -ne "false") {
        throw "core.bare was not preserved for the main worktree."
    }

    $sh = Join-Path (Split-Path (Split-Path $git -Parent) -Parent) "bin\sh.exe"
    if (-not (Test-Path $sh)) {
        throw "Git Bash was not found: $sh"
    }

    $hook = Join-Path $hooksRoot "post-commit"
    $env:GITNEXUS_HOOK_TEST_LOG = Join-Path $caseRoot "hook.log"
    Push-Location $featureRoot
    try {
        $previousErrorActionPreference = $ErrorActionPreference
        $ErrorActionPreference = "Continue"

        $env:GITNEXUS_HOOK_TEST_EXIT = "0"
        $successOutput = (& $sh -c 'PATH=/mingw64/bin:/usr/bin:$PATH; exec "$@"' sh $hook 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) {
            throw "Successful reindex hook invocation failed: $successOutput"
        }
        $env:GITNEXUS_HOOK_TEST_EXIT = "1"
        $failureOutput = (& $sh -c 'PATH=/mingw64/bin:/usr/bin:$PATH; exec "$@"' sh $hook 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) {
            throw "Fail-open reindex hook invocation returned non-zero: $failureOutput"
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
        Pop-Location
    }
    if (-not (Test-Path $env:GITNEXUS_HOOK_TEST_LOG)) {
        throw "Post-commit hook did not invoke the stub. Success output: $successOutput Failure output: $failureOutput"
    }
    $invocations = Get-Content -LiteralPath $env:GITNEXUS_HOOK_TEST_LOG
    if ($invocations.Count -ne 2 -or $invocations[0] -ne "invoked:0" -or $invocations[1] -ne "invoked:1") {
        throw "Post-commit hook did not invoke the stub for both success and failure paths."
    }

    $idempotentOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
        throw "Activation was not idempotent for .githooks: $idempotentOutput"
    }

    Add-Content -LiteralPath (Join-Path $mainRoot ".git\config") -Value "`n[core]`n`t hooksPath ="
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $emptySharedOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) {
            throw "Activation did not accept an empty shared hooks path: $emptySharedOutput"
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $emptySharedPath = & $git -C $featureRoot config --local --get core.hooksPath 2>$null
    if ($LASTEXITCODE -eq 0) {
        throw "Activation did not clear the empty shared hooks path."
    }
    if ($LASTEXITCODE -ne 1) {
        throw "Failed to verify removal of the empty shared hooks path."
    }

    Invoke-Git @("-C", $featureRoot, "config", "--worktree", "--unset-all", "core.hooksPath")
    $featureWorktreeConfig = (& $git -C $featureRoot rev-parse --git-path config.worktree | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to resolve the feature worktree configuration file."
    }
    Add-Content -LiteralPath $featureWorktreeConfig -Value "`n[core]`n`t hooksPath =   "
    $whitespaceWorktreeOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
        throw "Activation did not accept a whitespace active worktree hooks path: $whitespaceWorktreeOutput"
    }
    $whitespaceWorktreePath = (& $git -C $featureRoot config --worktree --get core.hooksPath | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $whitespaceWorktreePath -ne ".githooks") {
        throw "Activation did not replace the whitespace active worktree hooks path."
    }

    Invoke-Git @("-C", $featureRoot, "config", "--worktree", "core.hooksPath", "../user-hooks")
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $worktreeRefusalOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
        if ($LASTEXITCODE -eq 0) {
            throw "Activation overwrote an active worktree hooks path."
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $worktreeHooksPath = (& $git -C $featureRoot config --worktree --get core.hooksPath | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $worktreeHooksPath -ne "../user-hooks") {
        throw "Activation did not preserve the active worktree hooks path: $worktreeRefusalOutput"
    }
    Invoke-Git @("-C", $featureRoot, "config", "--worktree", "core.hooksPath", ".githooks")

    Invoke-Git @("-C", $featureRoot, "config", "--local", "core.hooksPath", "../user-hooks")
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $refusalOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
        if ($LASTEXITCODE -eq 0) {
            throw "Activation overwrote a different shared hooks path."
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $sharedHooksPath = (& $git -C $featureRoot config --local --get core.hooksPath | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $sharedHooksPath -ne "../user-hooks") {
        throw "Activation did not preserve the different shared hooks path: $refusalOutput"
    }

    Invoke-Git @("-C", $featureRoot, "config", "--local", "core.hooksPath", ".githooks")
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $sharedGitNexusPathOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
        $sharedGitNexusPathExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($sharedGitNexusPathExitCode -eq 0) { throw "Activation assumed a shared .githooks path belonged to GitNexus." }
    $sharedGitNexusPath = (& $git -C $featureRoot config --local --get core.hooksPath | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $sharedGitNexusPath -ne ".githooks") { throw "Activation did not preserve the shared .githooks path: $sharedGitNexusPathOutput" }


    Write-Output "GitNexus enablement worktree and hook behavior tests passed."
}
finally {
    Remove-Item -LiteralPath $caseRoot -Recurse -Force -ErrorAction SilentlyContinue
}
