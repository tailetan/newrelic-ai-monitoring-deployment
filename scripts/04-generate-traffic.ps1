<#
.SYNOPSIS
  Step 4 - Generate realistic traffic so New Relic has data to show
  (APM, distributed traces, errors, logs and AI Monitoring LLM events).

.DESCRIPTION
  All requests go through the frontend (Node.js) so every call produces a distributed trace:
    browser/script -> frontend -> backend-api (.NET) -> PostgreSQL
    browser/script -> frontend -> ai-chatbot (Python) -> Ollama (LLM)
  A port-forward to svc/frontend is started automatically on http://localhost:5000.

.EXAMPLE
  .\scripts\04-generate-traffic.ps1                 # 10 rounds
  .\scripts\04-generate-traffic.ps1 -Rounds 30 -IncludeErrors
#>
param(
    [int]$Rounds = 10,
    [switch]$IncludeErrors,
    [int]$LocalPort = 5000
)
. (Join-Path $PSScriptRoot 'common.ps1')
Assert-Command kubectl

$base = "http://localhost:$LocalPort"
$pf = $null
try {
    Invoke-WebRequest "$base/health" -UseBasicParsing -TimeoutSec 3 | Out-Null
    Write-Ok "Using existing port-forward on $base"
} catch {
    Write-Step "Starting port-forward svc/frontend ${LocalPort}:80"
    $pf = Start-Process kubectl -ArgumentList "port-forward svc/frontend ${LocalPort}:80 -n $Namespace" -PassThru -WindowStyle Hidden
    Start-Sleep -Seconds 4
}

$questions = @(
    'What is observability in one sentence?',
    'Explain distributed tracing briefly.',
    'What is Kubernetes?',
    'Give me two tips to reduce API latency.',
    'What does an APM tool measure?',
    'What is a large language model?'
)
$errorPaths = @('simulate-error', 'simulate-critical-error', 'simulate-timeout', 'simulate-database-error',
    'simulate-custom-exception/sql', 'simulate-unhandled-exception', 'simulate-warning', 'simulate-info')

function Send([string]$Method, [string]$Path, $Body = $null, [int]$Timeout = 30) {
    $params = @{ Uri = "$base$Path"; Method = $Method; UseBasicParsing = $true; TimeoutSec = $Timeout }
    if ($Body) { $params.Body = ($Body | ConvertTo-Json -Compress); $params.ContentType = 'application/json' }
    try {
        $r = Invoke-WebRequest @params
        Write-Host ("  {0,-6} {1,-55} {2}" -f $Method, $Path, $r.StatusCode) -ForegroundColor Green
        return $r.Content
    } catch {
        $code = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 'ERR' }
        Write-Host ("  {0,-6} {1,-55} {2}" -f $Method, $Path, $code) -ForegroundColor Yellow
        return $null
    }
}

try {
    for ($i = 1; $i -le $Rounds; $i++) {
        Write-Step "Round $i / $Rounds"
        Send GET '/' | Out-Null
        Send GET '/api/v1/users' | Out-Null
        $stamp = Get-Date -Format 'HHmmssfff'
        Send POST '/api/v1/users' @{ firstName = 'Load'; lastName = "Test$i"; email = "load.$stamp@example.com" } | Out-Null
        $users = Send GET '/api/v1/users' | ConvertFrom-Json
        $mine = @($users | Where-Object { $_.email -eq "load.$stamp@example.com" })
        if ($mine.Count -gt 0) {
            $id = $mine[0].id
            Send GET "/api/v1/users/$id" | Out-Null
            Send PUT "/api/v1/users/$id" @{ firstName = 'Load'; lastName = "Updated$i"; email = "load.$stamp@example.com" } | Out-Null
            Send DELETE "/api/v1/users/$id" | Out-Null
        }
        Send GET '/api/v1/users/999999' | Out-Null      # not found -> error path

        $q = $questions[($i - 1) % $questions.Count]
        $answer = Send POST '/api/chat' @{ message = $q } 120
        if ($answer) { Write-Host "    AI: $((($answer | ConvertFrom-Json).response) -replace '\s+', ' ')" -ForegroundColor DarkGray }

        if ($IncludeErrors) {
            foreach ($p in $errorPaths) { Send GET "/api/v1/users/$p" | Out-Null }
        }
        Start-Sleep -Seconds 2
    }
    Write-Ok 'Traffic generated. Data appears in New Relic within 1-5 minutes.'
} finally {
    if ($pf) { Stop-Process -Id $pf.Id -ErrorAction SilentlyContinue }
}
