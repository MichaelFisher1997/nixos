#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$letters = @(Get-Content "$PSScriptRoot\drives.txt" | Where-Object { $_ })
if ($letters -notmatch '^[G-Z]$') { throw 'Invalid drive letter' }

if ($letters.Count) {
    if (!(Get-Service WinFsp.Launcher -ErrorAction SilentlyContinue)) {
        $msi = Start-Process msiexec.exe -Wait -PassThru -ArgumentList "/i `"$PSScriptRoot\winfsp.msi`" /qn /norestart"
        if ($msi.ExitCode -notin 0,3010) { throw "WinFsp installation failed: $($msi.ExitCode)" }
    }
    pnputil.exe /add-driver "$PSScriptRoot\viofs.inf" /install
    if ($LASTEXITCODE -notin 0,259,3010) { throw "VirtIO-FS installation failed: $LASTEXITCODE" }
}

# Each service mounts one tag globally, including before an RDP logon.
$dir = "$env:ProgramFiles\Win11Shares"
$exe = "$dir\virtiofs.exe"
$owned = Get-CimInstance Win32_Service | Where-Object {
    $_.Name -match '^Win11Share-[G-Z]$' -and $_.PathName.StartsWith("`"$exe`" ")
}
foreach ($service in $owned) {
    Stop-Service $service.Name
    if ($service.Name.Substring(11) -notin $letters) {
        sc.exe delete $service.Name
        if ($LASTEXITCODE) { throw "Cannot unregister $($service.Name)" }
    }
}
& "$PSScriptRoot\mount-nfs.ps1"
if (!$letters.Count) { return }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Copy-Item "$PSScriptRoot\virtiofs.exe" $exe -Force
foreach ($letter in $letters) {
    $name = "Win11Share-$letter"
    if (!(Get-Service $name -ErrorAction SilentlyContinue)) {
        New-Service -Name $name -BinaryPathName "`"$exe`" -t win11-$letter -m ${letter}: -i" `
            -StartupType Automatic -DependsOn WinFsp.Launcher,VirtioFsDrv | Out-Null
    } elseif ($name -notin $owned.Name) {
        throw "Service name already in use: $name"
    }
    # Recover if virtiofs.exe crashes while Windows resumes its devices.
    sc.exe failure $name reset= 86400 actions= restart/5000/restart/15000/restart/60000
    if ($LASTEXITCODE) { throw "Cannot configure recovery for $name" }
    Start-Service $name
}
foreach ($letter in $letters) {
    $deadline = (Get-Date).AddSeconds(20)
    while (!(Test-Path "${letter}:\")) {
        if ((Get-Date) -gt $deadline) { throw "Mount failed: ${letter}:" }
        Start-Sleep -Milliseconds 500
    }
    Write-Host "Mounted win11-$letter as ${letter}:"
}
$run = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Get-ItemProperty $run -Name MapHostDrives -ErrorAction SilentlyContinue).MapHostDrives -like '*\map-drives.ps1') {
    Remove-ItemProperty $run -Name MapHostDrives
}
