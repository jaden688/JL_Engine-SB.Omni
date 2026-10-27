$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
Set-Location $Root
$env:SPARKBYTE_HOST = '127.0.0.1'
$env:SPARKBYTE_PORT = '8081'
$env:SPARKBYTE_LAUNCH_BROWSER = '0'
$env:SPARKBYTE_SKIP_PKG_INSTANTIATE = '1'
$env:SPARKBYTE_UI = 'http://127.0.0.1:8081/'
$SetupMarker = Join-Path $Root '.install-complete'
if (-not (Test-Path $SetupMarker)) {
    try {
        & (Join-Path $Root 'packaging\windows\install-windows.ps1')
        Set-Content -Path $SetupMarker -Value 'ok' -Encoding ascii
    } catch {
        Write-Host "`nSetup failed: $_" -ForegroundColor Red
        Read-Host 'Press Enter to close'
        exit 1
    }
}
$JuliaCmd = Get-Command julia -ErrorAction SilentlyContinue
$JuliaPath = if ($JuliaCmd) { $JuliaCmd.Source } else { $null }
if (-not $JuliaPath) {
    $JuliaCandidates = @("$env:USERPROFILE\.juliaup\bin\julia.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\julia.exe")
    foreach ($Candidate in $JuliaCandidates) { if (Test-Path $Candidate) { $JuliaPath = $Candidate; break } }
}
if (-not $JuliaPath) { Write-Host 'Julia not found. Run install-windows.ps1 again.' -ForegroundColor Red; Read-Host 'Press Enter'; exit 1 }
$env:PATH = "$(Join-Path $Root '.venv\Scripts');$env:PATH"
$env:JULIA_PYTHONCALL_EXE = Join-Path $Root '.venv\Scripts\python.exe'
$JuliaArgs = @()
$Juliaup = Get-Command juliaup -ErrorAction SilentlyContinue
if ($Juliaup) { $JuliaArgs = @('+1.12.6') }
$Health = 'http://127.0.0.1:8081/health'
try { Invoke-WebRequest -UseBasicParsing $Health -TimeoutSec 2 | Out-Null; Start-Process $env:SPARKBYTE_UI; exit 0 } catch {}
Write-Host 'Starting JL Engine. First startup can take a few minutes...' -ForegroundColor Cyan
$Engine = Start-Process -FilePath $JuliaPath -ArgumentList ($JuliaArgs + @('--project=.', 'sparkbyte.jl')) -WorkingDirectory $Root -PassThru -NoNewWindow
for ($i=0; $i -lt 450; $i++) {
    if ($Engine.HasExited) { Write-Host 'Engine exited before becoming healthy.' -ForegroundColor Red; Read-Host 'Press Enter'; exit 1 }
    try { Invoke-WebRequest -UseBasicParsing $Health -TimeoutSec 2 | Out-Null; Start-Process $env:SPARKBYTE_UI; Write-Host 'JL Engine is ready.' -ForegroundColor Green; Wait-Process -Id $Engine.Id; exit 0 } catch {}
    Start-Sleep -Seconds 2
}
Stop-Process -Id $Engine.Id -Force -ErrorAction SilentlyContinue
Write-Host 'JL Engine did not become healthy within 15 minutes.' -ForegroundColor Red
Read-Host 'Press Enter to close'
exit 1
