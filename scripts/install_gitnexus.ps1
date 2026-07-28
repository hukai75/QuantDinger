if ($args.Count -gt 0) {
    throw "GitNexus installer only installs gitnexus@1.6.9 and accepts no arguments."
}
$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$nodeRoot = $null
$candidateRoot = Split-Path $repoRoot -Parent
while ($candidateRoot) {
    $candidateNodeRoot = Join-Path $candidateRoot ".tools\node-v22.23.1-win-x64"
    $candidateNpm = Join-Path $candidateNodeRoot "npm.cmd"
    if (Test-Path $candidateNpm) {
        $nodeRoot = $candidateNodeRoot
        $npm = $candidateNpm
        break
    }

    $parentRoot = Split-Path $candidateRoot -Parent
    if ($parentRoot -eq $candidateRoot) {
        break
    }
    $candidateRoot = Split-Path $candidateRoot -Parent
}
$prefix = Join-Path $repoRoot ".local_tools\gitnexus"

if (-not $nodeRoot) {
    throw "Workspace npm runtime not found while searching ancestor directories above: $repoRoot"
}
$env:Path = "$nodeRoot;$env:Path"
New-Item -ItemType Directory -Force -Path $prefix | Out-Null
$env:GITNEXUS_SKIP_OPTIONAL_GRAMMARS = "1"
& $npm install --prefix $prefix --no-package-lock --save-exact "gitnexus@1.6.9"
if ($LASTEXITCODE -ne 0) {
    throw "GitNexus installation failed."
}
$cli = Join-Path $prefix "node_modules\gitnexus\dist\cli\index.js"
& (Join-Path $nodeRoot "node.exe") $cli --version
if ($LASTEXITCODE -ne 0) {
    throw "GitNexus CLI verification failed."
}
