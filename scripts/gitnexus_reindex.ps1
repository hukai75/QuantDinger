param(
    [switch]$Force
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$gitCommand = Get-Command git.exe -ErrorAction SilentlyContinue
if (-not $gitCommand) {
    $gitCommand = Get-Command git -ErrorAction SilentlyContinue
}
if ($gitCommand) {
    $gitDirectory = Split-Path $gitCommand.Source -Parent
}
else {
    $gitDirectory = "C:\Program Files\Git\cmd"
    if (-not (Test-Path (Join-Path $gitDirectory "git.exe"))) {
        throw "Git executable was not found on PATH or in the standard Git for Windows location."
    }
}
if ((($env:Path -split [System.IO.Path]::PathSeparator) -notcontains $gitDirectory)) {
    $env:Path = "$gitDirectory$([System.IO.Path]::PathSeparator)$env:Path"
}
$nodeRoot = $null
$candidateRoot = Split-Path $repoRoot -Parent
while ($candidateRoot) {
    $candidateNodeRoot = Join-Path $candidateRoot ".tools\node-v22.23.1-win-x64"
    $candidateNode = Join-Path $candidateNodeRoot "node.exe"
    if (Test-Path $candidateNode) {
        $nodeRoot = $candidateNodeRoot
        $node = $candidateNode
        break
    }

    $parentRoot = Split-Path $candidateRoot -Parent
    if ($parentRoot -eq $candidateRoot) {
        break
    }
    $candidateRoot = $parentRoot
}

if (-not $nodeRoot) {
    throw "Workspace Node runtime not found while searching ancestor directories above: $repoRoot"
}

$cli = Join-Path $repoRoot ".local_tools\gitnexus\node_modules\gitnexus\dist\cli\index.js"
if (-not (Test-Path $cli)) {
    throw "Project-local GitNexus CLI not found: $cli"
}

$gitnexusRoot = Join-Path $repoRoot ".gitnexus"
$logDirectory = Join-Path $gitnexusRoot "logs"
$logPath = Join-Path $logDirectory "reindex.log"
$lockPath = Join-Path $gitnexusRoot "reindex.lock"
New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null

$lock = $null
try {
    try {
        $lock = [System.IO.File]::Open(
            $lockPath,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
    }
    catch [System.IO.IOException] {
        Write-Output "GitNexus reindex already running; skipping."
        exit 0
    }

    $arguments = @("analyze", $repoRoot, "--skip-agents-md", "--skip-skills")
    if ($Force) {
        $arguments += "--force"
    }
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        & $node $cli @arguments 2>&1 | Tee-Object -FilePath $logPath -Append -ErrorAction Stop
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($exitCode -ne 0 -and -not $Force) {
        Write-Warning "GitNexus incremental reindex failed; retrying with --force."
        $arguments += "--force"
        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            & $node $cli @arguments 2>&1 | Tee-Object -FilePath $logPath -Append -ErrorAction Stop
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
    }
    if ($exitCode -ne 0) {
        throw "GitNexus reindex failed. See $logPath"
    }
}
finally {
    if ($lock) {
        $lock.Dispose()
    }
}
