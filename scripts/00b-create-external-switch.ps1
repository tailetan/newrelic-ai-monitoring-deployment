<#
.SYNOPSIS
  OPTIONAL - only if minikube times out waiting for an IP ("create host timed out").
  Run in an ELEVATED PowerShell ("Run as Administrator").

.DESCRIPTION
  minikube's default Hyper-V network ("Default Switch") gets its IP addresses from a DHCP service on the
  Windows host. On company-managed laptops the firewall policy often ignores local rules on the Public
  profile (AllowLocalFirewallRules = False), which blocks that DHCP traffic, so the VM never gets an IP.

  This script creates an EXTERNAL virtual switch bridged to your active physical network adapter (Wi-Fi or
  Ethernet). The minikube VM then gets its IP directly from your router, bypassing the blocked host DHCP.
  Your connection drops for ~10 seconds while the switch is created.

  01-setup-minikube.ps1 automatically uses this switch when it exists.
  Remove later with:  Remove-VMSwitch -Name minikube-external -Force
#>
param([string]$SwitchName = 'minikube-external')
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Please run this script in PowerShell opened with "Run as Administrator".' }

if (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue) {
    Write-Host "Switch '$SwitchName' already exists." -ForegroundColor Green
    return
}

# Physical adapter that currently carries the default route (Wi-Fi or Ethernet)
$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' |
    Where-Object { (Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue).HardwareInterface } |
    Sort-Object RouteMetric | Select-Object -First 1
if (-not $route) { throw 'No physical network adapter with internet access found.' }
$adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex

Write-Host "=== Creating external switch '$SwitchName' on adapter '$($adapter.Name)' ($($adapter.InterfaceDescription)) ===" -ForegroundColor Cyan
Write-Host 'Network will drop for a few seconds...' -ForegroundColor Yellow
New-VMSwitch -Name $SwitchName -NetAdapterName $adapter.Name -AllowManagementOS $true | Format-List Name, SwitchType, NetAdapterInterfaceDescription

Write-Host "`nDone. Next: .\scripts\01-setup-minikube.ps1 (it will use '$SwitchName')." -ForegroundColor Green
