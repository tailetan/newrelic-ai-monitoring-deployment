<#
.SYNOPSIS
  Step 1 - Infrastructure: install kubectl / helm / minikube (portable, no admin) and start a
  local Kubernetes cluster on Windows using the Hyper-V driver. Windows replacement for k3s-setup/setup-k3s.sh.

.PARAMETER Cpus / Memory / DiskSize
  Size of the minikube VM. Defaults fit the full stack (apps + PostgreSQL + Ollama + New Relic bundle).
#>
param(
    [int]$Cpus = 4,
    [int]$Memory = 6144,
    [string]$DiskSize = '40g',
    [string]$KubernetesVersion = 'v1.31.4',
    # Hyper-V switch for the VM. Empty = 'minikube-external' if it exists (see 00b-create-external-switch.ps1),
    # otherwise minikube's default ("Default Switch").
    [string]$VirtualSwitch = ''
)
. (Join-Path $PSScriptRoot 'common.ps1')

# ---------------------------------------------------------------- tools
Write-Step 'Installing CLI tools (portable, into %USERPROFILE%\tools\bin)'
New-Item -ItemType Directory -Force $ToolsBin | Out-Null
$ProgressPreference = 'SilentlyContinue'

if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
    Invoke-WebRequest "https://dl.k8s.io/release/$KubernetesVersion/bin/windows/amd64/kubectl.exe" -OutFile "$ToolsBin\kubectl.exe"
}
if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
    $tmp = Join-Path $env:TEMP 'helm-dl'; New-Item -ItemType Directory -Force $tmp | Out-Null
    Invoke-WebRequest 'https://get.helm.sh/helm-v3.16.3-windows-amd64.zip' -OutFile "$tmp\helm.zip"
    Expand-Archive -Force "$tmp\helm.zip" -DestinationPath $tmp
    Copy-Item "$tmp\windows-amd64\helm.exe" "$ToolsBin\helm.exe" -Force
}
if (-not (Get-Command minikube -ErrorAction SilentlyContinue)) {
    Invoke-WebRequest 'https://github.com/kubernetes/minikube/releases/latest/download/minikube-windows-amd64.exe' -OutFile "$ToolsBin\minikube.exe"
}
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if ($userPath -notlike "*$ToolsBin*") { [Environment]::SetEnvironmentVariable('Path', "$userPath;$ToolsBin", 'User') }

kubectl version --client
helm version --short
minikube version --short
Write-Ok 'kubectl, helm and minikube are available'

# ---------------------------------------------------------------- Hyper-V check
Write-Step 'Checking Hyper-V'
if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) {
    throw 'Hyper-V is not enabled. Run scripts\00-enable-hyperv.ps1 as Administrator and reboot first.'
}
Write-Ok 'Hyper-V is enabled'

# ---------------------------------------------------------------- cluster
Write-Step "Starting minikube (hyperv, $Cpus CPU, $Memory MB RAM, $DiskSize disk, Kubernetes $KubernetesVersion)"
$status = Invoke-Soft minikube status --format '{{.Host}}'
if ($status -eq 'Running') {
    Write-Ok 'minikube is already running'
} else {
    if (-not $VirtualSwitch -and (Get-VMSwitch -Name 'minikube-external' -ErrorAction SilentlyContinue)) {
        $VirtualSwitch = 'minikube-external'
    }
    $startArgs = @('start', '--driver=hyperv', "--cpus=$Cpus", "--memory=$Memory", "--disk-size=$DiskSize",
        "--kubernetes-version=$KubernetesVersion")
    if ($VirtualSwitch) {
        Write-Host "Using Hyper-V switch: $VirtualSwitch"
        $startArgs += "--hyperv-virtual-switch=$VirtualSwitch"
    }
    Invoke-Checked minikube @startArgs
}
Invoke-Checked minikube addons enable metrics-server

# ---------------------------------------------------------------- helm repos
Write-Step 'Configuring Helm repositories'
Invoke-Soft helm repo add bitnami https://charts.bitnami.com/bitnami
Invoke-Soft helm repo add newrelic https://helm-charts.newrelic.com
Invoke-Checked helm repo update

# ---------------------------------------------------------------- verify
Write-Step 'Verifying cluster'
Invoke-Checked kubectl get nodes -o wide
Invoke-Checked kubectl cluster-info
Write-Ok "Cluster is ready. Next: scripts\02-deploy-postgresql.ps1"
