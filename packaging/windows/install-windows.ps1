$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
Set-Location $Root
function Say($Message) { Write-Host "`n[JL Engine] $Message" -ForegroundColor Cyan }
function HasCommand($Name) { return [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

if (-not (Test-Path '.env')) {
    Copy-Item '.env.example' '.env'
    Say 'Created local .env. Existing credentials/configuration are never overwritten.'
}

if (-not (HasCommand 'julia')) {
    if (HasCommand 'winget') {
        Say 'Installing Juliaup using Windows Package Manager...'
        winget install --id Julialang.Juliaup --exact --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0) { throw 'Juliaup installation failed. Install Julia from https://julialang.org/downloads/ and rerun this launcher.' }
        $env:PATH = "$env:LOCALAPPDATA\Microsoft\WinGet\Links;$env:USERPROFILE\.juliaup\bin;$env:PATH"
    } else { throw 'Julia is missing and winget is unavailable. Install Juliaup from https://julialang.org/downloads/ and relaunch.' }
}
if (-not (HasCommand 'python')) {
    if (HasCommand 'winget') {
        Say 'Installing Python 3.12...'
        winget install --id Python.Python.3.12 --exact --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0) { throw 'Python installation failed. Install Python 3.10+ from https://www.python.org/downloads/windows/ and relaunch.' }
        $env:PATH = "$env:LOCALAPPDATA\Programs\Python\Python312;$env:LOCALAPPDATA\Programs\Python\Python312\Scripts;$env:PATH"
    } else { throw 'Python 3 is missing and winget is unavailable. Install Python 3.10+ from https://www.python.org/downloads/windows/ and relaunch.' }
}

$Julia = (Get-Command julia -ErrorAction Stop).Source
$JuliaArgs = @()
$Juliaup = Get-Command juliaup -ErrorAction SilentlyContinue
if ($Juliaup) {
    & $Juliaup.Source add 1.12.6
    if ($LASTEXITCODE -ne 0) { throw 'Could not install Julia 1.12.6.' }
    $JuliaArgs = @('+1.12.6')
} else {
    & $Julia --version | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Julia could not be launched.' }
}
$Python = (Get-Command python -ErrorAction Stop).Source
$PyVersion = & $Python -c 'import sys; print("%d.%d" % sys.version_info[:2])'
if ([version]$PyVersion -lt [version]'3.10') { throw "Python 3.10+ required; found $PyVersion" }
$VenvPython = Join-Path $Root '.venv\Scripts\python.exe'
if (-not (Test-Path $VenvPython)) {
    Say 'Creating isolated Python environment...'
    & $Python -m venv (Join-Path $Root '.venv')
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the Python environment.' }
}
$env:PATH = "$(Join-Path $Root '.venv\Scripts');$env:PATH"
$env:JULIA_PYTHONCALL_EXE = $VenvPython
$env:SPARKBYTE_SKIP_PKG_INSTANTIATE = '1'
Say 'Installing bounded Python runtime dependencies...'
& $VenvPython -m pip install -r (Join-Path $Root 'requirements.docker.txt')
if ($LASTEXITCODE -ne 0) { throw 'Python dependency installation failed.' }
Say 'Installing Playwright Chromium...'
& $VenvPython -m playwright install chromium
if ($LASTEXITCODE -ne 0) { throw 'Playwright Chromium installation failed.' }
Say 'Preparing locked Julia dependencies (first run may take several minutes)...'
& $Julia @JuliaArgs --project=$Root -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'
if ($LASTEXITCODE -ne 0) { throw 'Julia dependency setup failed.' }
Set-Content -Path (Join-Path $Root '.install-complete') -Value 'ok' -Encoding ascii
Say 'Setup complete. Launch SparkByte again to open the local UI.'
