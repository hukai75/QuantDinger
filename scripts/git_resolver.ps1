function Resolve-GitExecutable {
    $gitCommand = Get-Command git.exe -ErrorAction SilentlyContinue
    if (-not $gitCommand) { $gitCommand = Get-Command git -ErrorAction SilentlyContinue }
    if ($gitCommand -and (Test-Path $gitCommand.Source)) { return $gitCommand.Source }

    $fallback = "C:\Program Files\Git\cmd\git.exe"
    if (Test-Path $fallback) { return $fallback }
    throw "Git executable was not found on PATH or in the standard Git for Windows location."
}

function Add-GitDirectoryToPath {
    param([string]$GitExecutable)
    $gitDirectory = Split-Path $GitExecutable -Parent
    if ((($env:Path -split [System.IO.Path]::PathSeparator) -notcontains $gitDirectory)) {
        $env:Path = "$gitDirectory$([System.IO.Path]::PathSeparator)$env:Path"
    }
}