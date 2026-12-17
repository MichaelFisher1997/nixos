#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
foreach ($driver in 'NetKVM', 'vioscsi') {
    pnputil.exe /add-driver "$PSScriptRoot\drivers\$driver\$driver.inf" /install
    if ($LASTEXITCODE -eq 3010) { throw 'Restart Windows and run this script again before switching devices.' }
    # PnPUtil also returns 259 when a matching device is already up to date.
    if ($LASTEXITCODE -notin 0,259) { throw "Failed to install $driver ($LASTEXITCODE)" }
}
$packages = Get-WindowsDriver -Online | ForEach-Object { Split-Path $_.OriginalFileName -Leaf }
if ('netkvm.inf' -notin $packages) { throw 'NetKVM is missing from the Windows driver store.' }
$controller = Get-CimInstance Win32_SystemDriver -Filter "Name='vioscsi'"
$override = Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Services\vioscsi\StartOverride' -Name 0 -ErrorAction SilentlyContinue
if ($controller.State -ne 'Running' -or $controller.StartMode -ne 'Boot' -or $override) {
    throw 'VirtIO SCSI is not running as a boot driver. Keep SATA enabled.'
}
Write-Host 'VirtIO drivers staged. Shut Windows down fully before switching devices.'
