$ErrorActionPreference = 'Stop'
$stateDir = Join-Path $env:LOCALAPPDATA 'SelfHostAI'
$key = (Get-Content -LiteralPath (Join-Path $stateDir 'api-key.txt') -Raw).Trim()
$savedKey = $env:AI_API_KEY
$savedPort = $env:AI_PORT
$savedOllama = $env:OLLAMA_BASE_URL
try {
    $env:AI_API_KEY = $key
    $env:AI_PORT = '11436'
    $env:OLLAMA_BASE_URL = 'http://127.0.0.1:9'
    $gatewayPath = Join-Path $env:LOCALAPPDATA 'SelfHostAI\app\ai-gateway.mjs'
    $process = Start-Process -FilePath 'node.exe' -ArgumentList $gatewayPath `
        -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $stateDir 'unavailable-test.log') `
        -RedirectStandardError (Join-Path $stateDir 'unavailable-test-error.log')
} finally {
    $env:AI_API_KEY = $savedKey
    $env:AI_PORT = $savedPort
    $env:OLLAMA_BASE_URL = $savedOllama
}

try {
    Start-Sleep -Seconds 1
    try {
        Invoke-WebRequest 'http://127.0.0.1:11436/health' `
            -Headers @{ Authorization = "Bearer $key" } -UseBasicParsing | Out-Null
        $status = 200
    } catch {
        $status = [int]$_.Exception.Response.StatusCode
    }
    if ($status -notin 502, 503) { throw "Expected 502 or 503, got $status" }
    Write-Output "Unavailable upstream test: HTTP $status"
} finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id }
}
