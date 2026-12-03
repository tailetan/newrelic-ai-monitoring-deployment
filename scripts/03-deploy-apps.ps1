<#
.SYNOPSIS
  Step 3 - Deploy the applications (Windows version of script.sh / script-with-newrelic.sh).

.DESCRIPTION
  without-newrelic : secrets + Ollama + app/ manifests                      (Setup_Infrastructure guide)
  with-newrelic    : New Relic nri-bundle (Helm) + newrelic config/instrumentation
                     + secrets + Ollama + app-with-newrelic/ manifests      (New Relic AI Monitoring guide)

  Secrets are created from environment variables, never from files in git:
    NEW_RELIC_LICENSE_KEY  (required for with-newrelic)  New Relic "INGEST - LICENSE" key
    OPENAI_API_KEY         (optional)                    any value works with Ollama

.EXAMPLE
  $env:NEW_RELIC_LICENSE_KEY = '<your ingest license key>'
  .\scripts\03-deploy-apps.ps1 with-newrelic
  .\scripts\03-deploy-apps.ps1 delete
#>
param(
    [ValidateSet('with-newrelic', 'without-newrelic', 'delete')]
    [string]$Mode = 'with-newrelic'
)
. (Join-Path $PSScriptRoot 'common.ps1')
Assert-Command kubectl; Assert-Command helm

$appDir = if ($Mode -eq 'without-newrelic') { 'app' } else { 'app-with-newrelic' }

if ($Mode -eq 'delete') {
    Write-Step 'Deleting application resources'
    Invoke-Soft kubectl delete -f "$RepoRoot\app-with-newrelic" -n $Namespace --ignore-not-found
    Invoke-Soft kubectl delete -f "$RepoRoot\ollama" -n $Namespace --ignore-not-found
    Invoke-Soft kubectl delete secret ai-secrets newrelic-license-key appsettings-backend -n $Namespace --ignore-not-found
    Invoke-Soft kubectl delete -f "$RepoRoot\newrelic\newrelic-config.yaml" --ignore-not-found
    Invoke-Soft kubectl delete -f "$RepoRoot\newrelic\instrumentation.yaml" --ignore-not-found
    Write-Ok 'Deleted (New Relic bundle kept; remove it with: helm uninstall newrelic-bundle -n newrelic)'
    return
}

# ---------------------------------------------------------------- New Relic bundle
if ($Mode -eq 'with-newrelic') {
    $licenseKey = $env:NEW_RELIC_LICENSE_KEY
    if ([string]::IsNullOrWhiteSpace($licenseKey)) {
        throw 'NEW_RELIC_LICENSE_KEY is not set. In New Relic: profile > API keys > copy the "INGEST - LICENSE" key, then: $env:NEW_RELIC_LICENSE_KEY = "<key>"'
    }

    $valuesFile = Join-Path $RepoRoot 'newrelic\values.yaml'
    if (-not (Test-Path $valuesFile)) {
        Copy-Item (Join-Path $RepoRoot 'newrelic\values.yaml.sample') $valuesFile
        Write-Ok 'Created newrelic\values.yaml from values.yaml.sample (git-ignored)'
    }

    Write-Step 'Installing New Relic Kubernetes integration (newrelic/nri-bundle)'
    Invoke-Checked helm repo update newrelic
    Invoke-Checked helm upgrade --install newrelic-bundle newrelic/nri-bundle `
        --namespace newrelic --create-namespace `
        --values $valuesFile `
        --set "global.licenseKey=$licenseKey" `
        --set "global.cluster=$ClusterName" `
        --wait --timeout 10m
    Invoke-Checked kubectl get pods -n newrelic

    Write-Step 'Waiting for the New Relic agents operator (auto-instrumentation webhook)'
    Invoke-Checked kubectl wait --for=condition=Established crd/instrumentations.newrelic.com --timeout=180s
    Invoke-Checked kubectl wait --for=condition=Available deployment --all -n newrelic --timeout=300s

    Write-Step 'Applying New Relic agent config + auto-instrumentation'
    Invoke-Checked kubectl apply -f "$RepoRoot\newrelic\newrelic-config.yaml"
    Invoke-Checked kubectl apply -f "$RepoRoot\newrelic\instrumentation.yaml"

    Apply-Generated @('create', 'secret', 'generic', 'newrelic-license-key',
        "--from-literal=NEW_RELIC_LICENSE_KEY=$licenseKey", '-n', $Namespace)
}

# ---------------------------------------------------------------- application secrets
Write-Step 'Creating application secrets'
$openAiKey = if ($env:OPENAI_API_KEY) { $env:OPENAI_API_KEY } else { 'ollama' }
Apply-Generated @('create', 'secret', 'generic', 'ai-secrets', "--from-literal=openai-api-key=$openAiKey", '-n', $Namespace)

# appsettings.test.json -> secret "appsettings-backend" (mounted as /app/appsettings.json in backend-api)
Apply-Generated @('create', 'secret', 'generic', 'appsettings-backend',
    "--from-file=appsettings.json=$RepoRoot\appsettings.test.json", '-n', $Namespace)
Write-Ok 'Secrets ai-secrets, appsettings-backend created'

# ---------------------------------------------------------------- workloads
Write-Step 'Deploying Ollama (local LLM for the AI chatbot)'
Invoke-Checked kubectl apply -f "$RepoRoot\ollama\ollama.yaml" -n $Namespace

Write-Step "Deploying applications from $appDir\"
Invoke-Checked kubectl apply -f "$RepoRoot\$appDir" -n $Namespace

# Restart so pods pick up new images / secrets / instrumentation
foreach ($d in 'ai-chatbot', 'backend-api', 'frontend') {
    Invoke-Checked kubectl rollout restart "deployment/$d" -n $Namespace
}

Write-Step 'Waiting for rollouts'
foreach ($d in 'ollama', 'backend-api', 'ai-chatbot', 'frontend') {
    kubectl rollout status "deployment/$d" -n $Namespace --timeout=600s
    if ($LASTEXITCODE -ne 0) {
        kubectl get pods -n $Namespace
        throw "deployment/$d did not become ready"
    }
    Write-Ok "$d is running"
}

kubectl get pods,svc -n $Namespace
Write-Host ''
Write-Ok 'Applications deployed.'
Write-Host 'Open the UI:        kubectl port-forward svc/frontend 5000:80   ->  http://localhost:5000'
Write-Host 'Generate traffic:   .\scripts\04-generate-traffic.ps1'
