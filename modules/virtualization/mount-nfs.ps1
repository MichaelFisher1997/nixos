param([switch]$Mount)
$ErrorActionPreference = 'Stop'
$letter = '@DRIVE@'
$export = '@EXPORT@'
$task = 'Win11-MountNFS'

# Drive mappings belong to the interactive user's token, not SSH or SYSTEM.
if ($Mount) {
    $drive = "${letter}:"
    if (Get-PSDrive $letter -ErrorAction SilentlyContinue) { return }
    foreach ($attempt in 1..4) {
        mount.exe -o anon $export $drive
        if ($LASTEXITCODE -eq 0 -and (Test-Path "$drive\")) { exit 0 }
        Start-Sleep -Seconds 5
    }
    exit 1
}

if (!$letter) {
    if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $task -Confirm:$false
    }
    return
}
Enable-WindowsOptionalFeature -Online -FeatureName ClientForNFS-Infrastructure,NFS-Administration -All -NoRestart | Out-Null
$dir = "$env:ProgramFiles\Win11Shares"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Copy-Item $PSCommandPath "$dir\mount-nfs.ps1" -Force
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$action = New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" `
    -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dir\mount-nfs.ps1`" -Mount"
Register-ScheduledTask -TaskName $task -Principal $principal -Trigger $trigger -Action $action -Force | Out-Null
Start-ScheduledTask -TaskName $task
