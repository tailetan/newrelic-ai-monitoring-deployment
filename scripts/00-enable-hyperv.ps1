<#
.SYNOPSIS
  One-time Windows preparation: enable Hyper-V and allow your user to manage Hyper-V VMs.
  Run in an ELEVATED PowerShell ("Run as Administrator"), then REBOOT.

  After the reboot, minikube (driver=hyperv) can be used from a normal, non-admin terminal,
  because your user is a member of the local "Hyper-V Administrators" group.
#>
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Please run this script in PowerShell opened with "Run as Administrator".' }

Write-Host '=== Enabling Hyper-V (Microsoft-Hyper-V-All) ===' -ForegroundColor Cyan
$feature = Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Write-Host "RestartNeeded: $($feature.RestartNeeded)"

Write-Host '=== Adding current user to the "Hyper-V Administrators" group ===' -ForegroundColor Cyan
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$groupSid = 'S-1-5-32-578'   # well-known SID of "Hyper-V Administrators" (language independent)
$group = Get-LocalGroup -SID $groupSid
if (Get-LocalGroupMember -SID $groupSid -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $user }) {
    Write-Host "$user is already a member of $($group.Name)"
} else {
    Add-LocalGroupMember -SID $groupSid -Member $user
    Write-Host "$user added to $($group.Name)"
}

Write-Host "`nDone. Save your work and REBOOT Windows now (Restart-Computer)." -ForegroundColor Green
