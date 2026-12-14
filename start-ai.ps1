$ErrorActionPreference = 'Stop'
$stateDir = Join-Path $env:LOCALAPPDATA 'SelfHostAI'
$keyFile = Join-Path $stateDir 'api-key.txt'
New-Item -ItemType Directory -Path $stateDir -Force | Out-Null

if (-not (Test-Path -LiteralPath $keyFile)) {
    $bytes = [byte[]]::new(32)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($bytes)
    } finally {
        $rng.Dispose()
    }
    $key = [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
    Set-Content -LiteralPath $keyFile -Value $key -Encoding ascii
}

$previousKey = $env:AI_API_KEY
try {
    $ollamaReady = Test-NetConnection -ComputerName 127.0.0.1 -Port 11434 -InformationLevel Quiet -WarningAction SilentlyContinue
    if (-not $ollamaReady) {
        Start-Process -FilePath 'ollama' -ArgumentList 'serve' -WindowStyle Hidden `
            -RedirectStandardOutput (Join-Path $stateDir 'ollama.log') `
            -RedirectStandardError (Join-Path $stateDir 'ollama-error.log')
        $deadline = [DateTime]::UtcNow.AddSeconds(30)
        do {
            Start-Sleep -Milliseconds 500
            $ollamaReady = Test-NetConnection -ComputerName 127.0.0.1 -Port 11434 -InformationLevel Quiet -WarningAction SilentlyContinue
        } until ($ollamaReady -or [DateTime]::UtcNow -ge $deadline)
        if (-not $ollamaReady) { throw 'Ollama did not start on port 11434' }
    }
    $env:AI_API_KEY = (Get-Content -LiteralPath $keyFile -Raw).Trim()
    & node (Join-Path $PSScriptRoot 'ai-gateway.mjs')
} finally {
    $env:AI_API_KEY = $previousKey
}
