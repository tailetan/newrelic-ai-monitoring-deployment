# Shared helpers for the deployment scripts (dot-sourced).
$ErrorActionPreference = 'Stop'

$RepoRoot    = Split-Path -Parent $PSScriptRoot
$ClusterName = 'minikube-newrelic-demo'   # name shown in New Relic Kubernetes explorer
$Namespace   = 'default'

# Make the portable tools installed by 01-setup-minikube.ps1 available in this session
$ToolsBin = Join-Path $env:USERPROFILE 'tools\bin'
if ((Test-Path $ToolsBin) -and ($env:Path -notlike "*$ToolsBin*")) { $env:Path = "$env:Path;$ToolsBin" }

function Write-Step([string]$Message)    { Write-Host "`n=== $Message ===" -ForegroundColor Cyan }
function Write-Ok([string]$Message)      { Write-Host "[OK] $Message" -ForegroundColor Green }
function Write-Warn2([string]$Message)   { Write-Host "[WARN] $Message" -ForegroundColor Yellow }

# Run a native command and stop if it fails (PowerShell 5.1 does not do this by itself)
function Invoke-Checked {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Command failed ($LASTEXITCODE): $Exe $($Arguments -join ' ')" }
}

# kubectl create ... --dry-run=client -o yaml | kubectl apply -f -   (idempotent create)
function Apply-Generated {
    param([Parameter(Mandatory)][string[]]$CreateArgs)
    $yaml = & kubectl @CreateArgs --dry-run=client -o yaml
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($CreateArgs -join ' ') failed" }
    $yaml | kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw "kubectl apply failed for $($CreateArgs -join ' ')" }
}

# Run a native command that is allowed to fail; returns its combined output as text.
# (In Windows PowerShell 5.1, redirecting stderr under ErrorActionPreference=Stop would throw.)
function Invoke-Soft {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    $ErrorActionPreference = 'Continue'
    $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" }
    return ($out -join "`n").Trim()
}

function Assert-Command([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "'$Name' not found in PATH. Run scripts\01-setup-minikube.ps1 first."
    }
}
