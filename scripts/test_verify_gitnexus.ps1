$ErrorActionPreference = "Stop"

$verifier = Join-Path $PSScriptRoot "verify_gitnexus.ps1"
$knownWarning = "FTS indexes missing $([char]0x2014) keyword search degraded. Run: gitnexus analyze --repair-fts (or gitnexus analyze --force) to rebuild indexes."

& powershell -NoProfile -ExecutionPolicy Bypass -File $verifier -FtsProbeWarning $knownWarning
if ($LASTEXITCODE -ne 0) { throw "The documented FTS-degradation warning must be accepted." }

$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = "Continue"
    $unexpectedOutput = & powershell -NoProfile -ExecutionPolicy Bypass -File $verifier -FtsProbeWarning "permission denied" 2>&1
    $unexpectedExitCode = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
if ($unexpectedExitCode -eq 0) { throw "An unexpected FTS warning must fail acceptance." }
if (($unexpectedOutput | Out-String) -notmatch "Unexpected GitNexus FTS warning") { throw "Unexpected FTS warning did not fail closed." }

Write-Output "GitNexus FTS warning behavior tests passed."
