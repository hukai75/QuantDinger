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

& $git -C $repoRoot config core.hooksPath .githooks
if ($LASTEXITCODE -ne 0) {
    throw "Failed to set repository-local Git hooks path."
}

$hooksPath = (& $git -C $repoRoot config --get core.hooksPath).Trim()
if ($LASTEXITCODE -ne 0 -or $hooksPath -ne ".githooks") {
    throw "Git hooks path verification failed."
}

Write-Output "GitNexus hooks path: $hooksPath"
