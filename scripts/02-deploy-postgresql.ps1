<#
.SYNOPSIS
  Step 2 - Deploy PostgreSQL (Bitnami Helm chart) into namespace "database" and initialise testdb
  with postgresql/init-db.sql (users table + sample data). Windows version of deploy-postgresql-helm.sh.
#>
param([string]$ChartVersion = '16.7.4')
. (Join-Path $PSScriptRoot 'common.ps1')
Assert-Command kubectl; Assert-Command helm

$pgDir = Join-Path $RepoRoot 'postgresql'

Write-Step 'Creating namespace "database"'
Apply-Generated @('create', 'namespace', 'database')

Write-Step 'Creating ConfigMap postgresql-initdb from init-db.sql'
Apply-Generated @('create', 'configmap', 'postgresql-initdb', "--from-file=init-db.sql=$pgDir\init-db.sql", '--namespace', 'database')

Write-Step "Installing PostgreSQL (bitnami/postgresql $ChartVersion)"
helm upgrade --install postgresql bitnami/postgresql --version $ChartVersion `
    --namespace database --values "$pgDir\postgresql-values.yaml" --wait --timeout 10m
if ($LASTEXITCODE -ne 0) {
    Write-Warn2 'Classic Bitnami repo failed - retrying with the OCI chart registry'
    Invoke-Checked helm upgrade --install postgresql oci://registry-1.docker.io/bitnamicharts/postgresql --version $ChartVersion `
        --namespace database --values "$pgDir\postgresql-values.yaml" --wait --timeout 10m
}

Write-Step 'Testing database connection'
$pgPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(
    (kubectl get secret --namespace database postgresql -o jsonpath='{.data.postgres-password}')))
Invoke-Checked kubectl exec -n database postgresql-0 '--' env "PGPASSWORD=$pgPassword" psql -U postgres -d testdb -c 'SELECT version();'
Invoke-Checked kubectl exec -n database postgresql-0 '--' env "PGPASSWORD=$pgPassword" psql -U postgres -d testdb -c '\dt'
Invoke-Checked kubectl exec -n database postgresql-0 '--' env "PGPASSWORD=$pgPassword" psql -U postgres -d testdb -c 'SELECT id, email, first_name, last_name FROM users;'

Write-Host ''
Write-Host 'Host:     postgresql.database.svc.cluster.local'
Write-Host 'Port:     5432'
Write-Host 'Database: testdb'
Write-Host 'Username: appuser / postgres (passwords in secret "postgresql")'
kubectl get all -n database
Write-Ok 'PostgreSQL deployed. Next: build images (application repo) then scripts\03-deploy-apps.ps1'
