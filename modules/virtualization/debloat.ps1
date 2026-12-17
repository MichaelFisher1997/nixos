# Setup removes provisioned apps; also clean the profile at first sign-in.
param([switch]$CurrentUser)
$ErrorActionPreference = 'Stop'
$remove = @(
    'Clipchamp.Clipchamp',
    'Microsoft.BingNews',
    'Microsoft.BingWeather',
    'Microsoft.Copilot',
    'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.WindowsFeedbackHub',
    'Microsoft.GetHelp',
    'Microsoft.MicrosoftOfficeHub',
    'Microsoft.OneDrive.Photos',
    'Microsoft.PowerAutomateDesktop',
    'Microsoft.Todos',
    'Microsoft.Windows.DevHome',
    'Microsoft.YourPhone',
    'MSTeams'
)
if ($CurrentUser) {
    Get-AppxPackage |
        Where-Object { $_.Name -in $remove -and !$_.NonRemovable } |
        ForEach-Object {
            Write-Host "Removing $($_.Name)"
            Remove-AppxPackage -Package $_.PackageFullName
        }
    return
}
Get-AppxProvisionedPackage -Online |
    Where-Object { $_.DisplayName -in $remove } |
    ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName }

$policies = 'HKLM:\SOFTWARE\Policies\Microsoft'
function Set-Policy($path, $name, $value) {
    $key = "$policies\$path"
    if (!(Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    if ((Get-Item $key).GetValue($name) -eq $value) { return }
    New-ItemProperty -Path $key -Name $name -Value $value -PropertyType DWord -Force | Out-Null
}
Set-Policy 'Dsh' 'AllowNewsAndInterests' 0
Set-Policy 'Windows\OneDrive' 'DisableFileSyncNGSC' 1
Set-Policy 'Windows\DataCollection' 'AllowTelemetry' 1
Set-Policy 'Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
Set-Policy 'Edge' 'StartupBoostEnabled' 0
Set-Policy 'Edge' 'BackgroundModeEnabled' 0
Set-Policy 'Edge' 'ShowRecommendationsEnabled' 0
