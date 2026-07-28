$ErrorActionPreference = "Stop"

$enableSource = Join-Path $PSScriptRoot "enable_gitnexus.ps1"
$hookSource = Join-Path (Split-Path $PSScriptRoot -Parent) ".githooks\post-commit"
$git = (Get-Command git.exe -ErrorAction Stop).Source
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

try {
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
    Copy-Item $hookSource (Join-Path $hooksRoot "post-commit")
    New-Item -ItemType File -Force -Path $cli | Out-Null
    $stub = @(
        'param()',
        'Add-Content -LiteralPath $env:GITNEXUS_HOOK_TEST_LOG -Value "invoked:$env:GITNEXUS_HOOK_TEST_EXIT"',
        'exit [int]$env:GITNEXUS_HOOK_TEST_EXIT'
    )
    Set-Content -LiteralPath (Join-Path $scriptsRoot "gitnexus_reindex.ps1") -Value $stub

    $activationOutput = (& $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptsRoot "enable_gitnexus.ps1") 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
        throw "Activation failed: $activationOutput"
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

    Write-Output "GitNexus enablement worktree and hook behavior tests passed."
}
finally {
    Remove-Item -LiteralPath $caseRoot -Recurse -Force -ErrorAction SilentlyContinue
}
