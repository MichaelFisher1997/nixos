# Apply before the first user profile is created. Keep Store, Defender and Update.
$remove = @(
    'Clipchamp.Clipchamp',
    'Microsoft.BingNews',
    'Microsoft.BingWeather',
    'Microsoft.Copilot',
    'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.WindowsFeedbackHub'
)
Get-AppxProvisionedPackage -Online |
    Where-Object { $_.DisplayName -in $remove } |
    ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName }

$policies = 'HKLM:\SOFTWARE\Policies\Microsoft'
function Set-Policy($path, $name, $value) {
    $key = "$policies\$path"
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name $name -Value $value -PropertyType DWord -Force | Out-Null
}
Set-Policy 'Dsh' 'AllowNewsAndInterests' 0
Set-Policy 'Windows\OneDrive' 'DisableFileSyncNGSC' 1
Set-Policy 'Windows\DataCollection' 'AllowTelemetry' 1
Set-Policy 'Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
