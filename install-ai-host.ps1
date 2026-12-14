$ErrorActionPreference = 'Stop'

$nodeCommand = Get-Command node -ErrorAction Stop
$ollamaCommand = Get-Command ollama -ErrorAction Stop
$model = 'qwen3.5:4b'
$installDir = Join-Path $env:LOCALAPPDATA 'SelfHostAI\app'
$stateDir = Join-Path $env:LOCALAPPDATA 'SelfHostAI'
$startupDir = [Environment]::GetFolderPath('Startup')
$startupScript = Join-Path $startupDir 'SmartFnB-AI-Gateway.cmd'

New-Item -ItemType Directory -Path $installDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'ai-gateway.mjs') -Destination $installDir -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'start-ai.ps1') -Destination $installDir -Force

$models = & $ollamaCommand.Source list
if ($models -notmatch [regex]::Escape($model)) {
    & $ollamaCommand.Source pull $model
    if ($LASTEXITCODE -ne 0) { throw "Could not download $model" }
}

$launcher = '@echo off' + [Environment]::NewLine +
    'start "SmartFnB AI Gateway" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' +
    (Join-Path $installDir 'start-ai.ps1') + '"' + [Environment]::NewLine
Set-Content -LiteralPath $startupScript -Value $launcher -Encoding ascii

$existing = Get-NetTCPConnection -LocalPort 11435 -State Listen -ErrorAction SilentlyContinue
if (-not $existing) {
    Start-Process -FilePath 'powershell.exe' `
        -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $installDir 'start-ai.ps1')) `
        -WindowStyle Hidden `
        -RedirectStandardOutput (Join-Path $stateDir 'gateway.log') `
        -RedirectStandardError (Join-Path $stateDir 'gateway-error.log')
}

Start-Sleep -Seconds 2
$keyFile = Join-Path $stateDir 'api-key.txt'
if (-not (Test-Path -LiteralPath $keyFile)) { throw 'The gateway key was not created' }
$key = (Get-Content -LiteralPath $keyFile -Raw).Trim()
$health = Invoke-RestMethod 'http://127.0.0.1:11435/health' -Headers @{ Authorization = "Bearer $key" }
if (-not $health.ready -or $health.model -ne $model) { throw 'Gateway health check failed' }

Write-Host 'SmartFnB AI host is installed and healthy.'
Write-Host "Application: $installDir"
Write-Host "Key file: $keyFile"
Write-Host "Startup entry: $startupScript"
Write-Host "Node: $($nodeCommand.Source)"
Write-Host "Ollama: $($ollamaCommand.Source)"

