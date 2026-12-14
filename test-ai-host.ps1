param(
    [string]$BaseUrl = 'http://127.0.0.1:11435',
    [string]$KeyFile = (Join-Path $env:LOCALAPPDATA 'SelfHostAI\api-key.txt')
)

$ErrorActionPreference = 'Stop'
$base = $BaseUrl.TrimEnd('/')
$key = (Get-Content -LiteralPath $KeyFile -Raw).Trim()
$auth = @{ Authorization = "Bearer $key" }

function Get-HttpStatus([scriptblock]$Request) {
    try {
        return [int](& $Request).StatusCode
    } catch {
        if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }
        throw
    }
}

$results = [ordered]@{}
$results.missingKey = Get-HttpStatus { Invoke-WebRequest "$base/health" -UseBasicParsing }
$results.wrongKey = Get-HttpStatus { Invoke-WebRequest "$base/health" -Headers @{ Authorization = 'Bearer invalid' } -UseBasicParsing }
$healthResponse = Invoke-WebRequest "$base/health" -Headers $auth -UseBasicParsing
$results.health = $healthResponse.StatusCode
$health = $healthResponse.Content | ConvertFrom-Json
$modelsResponse = Invoke-WebRequest "$base/v1/models" -Headers $auth -UseBasicParsing
$results.models = $modelsResponse.StatusCode
$models = $modelsResponse.Content | ConvertFrom-Json

$chatBody = @{
    model = 'qwen3.5:4b'
    messages = @(@{ role = 'user'; content = 'Tra loi bang tieng Viet: thu do Viet Nam la gi?' })
    stream = $false
    max_tokens = 64
    reasoning_effort = 'none'
} | ConvertTo-Json -Depth 8 -Compress
$chatResponse = Invoke-WebRequest "$base/v1/chat/completions" -Method Post -Headers $auth `
    -ContentType 'application/json' -Body $chatBody -UseBasicParsing -TimeoutSec 100
$results.chat = $chatResponse.StatusCode

$schemaBody = @{
    model = 'qwen3.5:4b'
    messages = @(@{ role = 'user'; content = 'Tra JSON co truong result bang 12.' })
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
$schemaResponse = Invoke-WebRequest "$base/v1/chat/completions" -Method Post -Headers $auth `
    -ContentType 'application/json' -Body $schemaBody -UseBasicParsing -TimeoutSec 100
$schemaEnvelope = $schemaResponse.Content | ConvertFrom-Json
$schemaValue = $schemaEnvelope.choices[0].message.content | ConvertFrom-Json
$results.jsonSchema = $schemaResponse.StatusCode

if ($results.missingKey -ne 401 -or $results.wrongKey -ne 401) { throw 'Authentication test failed' }
if ($results.health -ne 200 -or -not $health.ready) { throw 'Health test failed' }
if ($results.models -ne 200 -or $models.data.id -notcontains 'qwen3.5:4b') { throw 'Model test failed' }
if ($results.chat -ne 200) { throw 'Vietnamese chat test failed' }
if ($results.jsonSchema -ne 200 -or $schemaValue.result -ne 12) { throw 'JSON schema test failed' }

[pscustomobject]$results

