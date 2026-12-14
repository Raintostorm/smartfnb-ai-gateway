$ErrorActionPreference = 'Stop'
$stateDir = Join-Path $env:LOCALAPPDATA 'SelfHostAI'

foreach ($port in 11434, 11435) {
    $listener = Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort $port -State Listen `
        -ErrorAction SilentlyContinue
    if (-not $listener) { continue }
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
    if ($port -eq 11434 -and $process.Name -ne 'ollama.exe') { throw 'Unexpected Ollama listener' }
    if ($port -eq 11435 -and ($process.Name -ne 'node.exe' -or $process.CommandLine -notmatch 'ai-gateway\.mjs')) {
        throw 'Unexpected gateway listener'
    }
    Stop-Process -Id $listener.OwningProcess
}

Start-Sleep -Seconds 1
Start-Process -FilePath 'powershell.exe' `
    -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $stateDir 'app\start-ai.ps1')) `
    -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $stateDir 'gateway.log') `
    -RedirectStandardError (Join-Path $stateDir 'gateway-error.log')

$deadline = [DateTime]::UtcNow.AddSeconds(45)
do {
    Start-Sleep -Seconds 1
    $ollamaUp = Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 11434 -State Listen -ErrorAction SilentlyContinue
    $gatewayUp = Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 11435 -State Listen -ErrorAction SilentlyContinue
} until (($ollamaUp -and $gatewayUp) -or [DateTime]::UtcNow -ge $deadline)
if (-not ($ollamaUp -and $gatewayUp)) { throw 'Services did not restart' }

$key = (Get-Content -LiteralPath (Join-Path $stateDir 'api-key.txt') -Raw).Trim()
$health = $null
$healthDeadline = [DateTime]::UtcNow.AddSeconds(45)
do {
    try {
        $health = Invoke-RestMethod 'http://127.0.0.1:11435/health' `
            -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 5
    } catch {
        Start-Sleep -Seconds 1
    }
} until ($health.ready -or [DateTime]::UtcNow -ge $healthDeadline)
if (-not $health.ready) { throw 'Health failed after restart' }
Write-Output "Restart test: PASS ($($health.model))"
