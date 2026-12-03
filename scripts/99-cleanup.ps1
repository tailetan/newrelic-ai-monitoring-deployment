<#
.SYNOPSIS
  Remove everything: apps, New Relic bundle, PostgreSQL, and (optionally) the minikube VM.
.EXAMPLE
  .\scripts\99-cleanup.ps1               # keep the cluster
  .\scripts\99-cleanup.ps1 -DeleteCluster
#>
param([switch]$DeleteCluster)
. (Join-Path $PSScriptRoot 'common.ps1')

& (Join-Path $PSScriptRoot '03-deploy-apps.ps1') delete
Invoke-Soft helm uninstall newrelic-bundle -n newrelic
Invoke-Soft helm uninstall postgresql -n database
Invoke-Soft kubectl delete namespace newrelic database --ignore-not-found

if ($DeleteCluster) {
    Invoke-Checked minikube delete
}
Write-Ok 'Cleanup finished'
