param(
    [Parameter(Mandatory = $true)][string]$BaseUrl,
    [Parameter(Mandatory = $true)][string]$KeyFile
)

$ErrorActionPreference = 'Stop'
$base = $BaseUrl.TrimEnd('/')
$key = (Get-Content -LiteralPath $KeyFile -Raw).Trim()

function Invoke-Curl([string[]]$Arguments, [string]$InputBody = '') {
    if ($InputBody) { $output = $InputBody | & curl.exe @Arguments }
    else { $output = & curl.exe @Arguments }
    if ($LASTEXITCODE -ne 0) { throw "curl failed with exit code $LASTEXITCODE" }
    return $output
}

$missing = Invoke-Curl @('-sS', '--max-time', '20', '-o', 'NUL', '-w', '%{http_code}', "$base/health")
$wrong = Invoke-Curl @('-sS', '--max-time', '20', '-o', 'NUL', '-w', '%{http_code}', '-H', 'Authorization: Bearer invalid', "$base/health")
$health = Invoke-Curl @('-sS', '--max-time', '20', '-H', "Authorization: Bearer $key", "$base/health") | ConvertFrom-Json
$models = Invoke-Curl @('-sS', '--max-time', '20', '-H', "Authorization: Bearer $key", "$base/v1/models") | ConvertFrom-Json
$payload = @{
    model = 'qwen3.5:4b'
    messages = @(@{ role = 'user'; content = 'Return JSON with result equal to 12.' })
    stream = $false
    max_tokens = 64
    temperature = 0
    reasoning_effort = 'none'
    response_format = @{
        type = 'json_schema'
        json_schema = @{
            name = 'answer'
            strict = $true
            schema = @{
                type = 'object'
                properties = @{ result = @{ type = 'integer' } }
                required = @('result')
                additionalProperties = $false
            }
        }
    }
} | ConvertTo-Json -Depth 12 -Compress
$chat = Invoke-Curl @('-sS', '--max-time', '100', '-H', "Authorization: Bearer $key", '-H', 'Content-Type: application/json', '--data-binary', '@-', "$base/v1/chat/completions") $payload | ConvertFrom-Json
$value = $chat.choices[0].message.content | ConvertFrom-Json

if ($missing -ne '401' -or $wrong -ne '401') { throw 'Remote authentication test failed' }
if (-not $health.ready) { throw 'Remote health test failed' }
if ($models.data.id -notcontains 'qwen3.5:4b') { throw 'Remote model test failed' }
if ($value.result -ne 12) { throw 'Remote JSON schema test failed' }

[pscustomobject]@{
    MissingKey = [int]$missing
    WrongKey = [int]$wrong
    Health = 200
    Models = 200
    JsonSchema = 200
    Result = $value.result
}

