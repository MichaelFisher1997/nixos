#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$key = (Get-Content -Raw "$PSScriptRoot\win11.pub").Trim()
if ($key -notmatch '^ssh-ed25519 [A-Za-z0-9+/=]+$') { throw 'Invalid VM public key' }

$service = Get-CimInstance Win32_Service -Filter "Name='sshd'"
if (!$service) {
    Write-Host 'Installing OpenSSH Server from disc...'
    $log = "$env:TEMP\win11-openssh-msi.log"
    $msi = Join-Path $PSScriptRoot 'openssh.msi'
    $arguments = "/i `"$msi`" ADDLOCAL=Server /qn /norestart /L*v `"$log`""
    $result = Start-Process msiexec.exe -ArgumentList $arguments -Wait -PassThru
    if ($result.ExitCode -notin 0,3010) {
        throw "OpenSSH installer failed ($($result.ExitCode)). See $log"
    }
    $service = Get-CimInstance Win32_Service -Filter "Name='sshd'"
}
if (!$service) { throw 'No sshd service found. Restart Windows and run ssh.cmd again.' }
$bin = Split-Path ([Environment]::ExpandEnvironmentVariables($service.PathName).Trim('"'))
if (!(Test-Path "$bin\sshd.exe")) { throw "Cannot locate sshd in $bin" }
Write-Host "Configuring SSH from $bin..."
$dir = "$env:ProgramData\ssh"
# Only SYSTEM and Administrators may modify the server's files. A directory
# created by an interactive administrator can inherit writable ProgramData ACLs.
function Protect-SshPath([string]$Path) {
    $acl = Get-Acl -LiteralPath $Path
    $flags = if (Test-Path -LiteralPath $Path -PathType Container) { 'OICI' } else { '' }
    $acl.SetSecurityDescriptorSddlForm("O:BAD:P(A;${flags};FA;;;SY)(A;${flags};FA;;;BA)")
    Set-Acl -LiteralPath $Path -AclObject $acl
}
foreach ($path in @($dir, "$dir\logs")) {
    New-Item -ItemType Directory -Force -Path $path | Out-Null
    Protect-SshPath $path
}
$authorized = "$dir\win11_authorized_keys"
Set-Content -Encoding ascii -Path $authorized -Value $key
Protect-SshPath $authorized

$config = "$dir\sshd_config"
if ((Test-Path $config) -and !(Test-Path "$config.before-win11")) {
    Copy-Item $config "$config.before-win11"
}
@'
AllowUsers @USER@
AuthenticationMethods publickey
PasswordAuthentication no
PubkeyAuthentication yes
AuthorizedKeysFile __PROGRAMDATA__/ssh/win11_authorized_keys
Subsystem sftp sftp-server.exe
'@ | Set-Content -Encoding ascii "$config.new"
& "$bin\ssh-keygen.exe" -A
if ($LASTEXITCODE) { throw 'SSH host key generation failed' }
Get-ChildItem -Path "$dir\ssh_host_*_key" -File | ForEach-Object { Protect-SshPath $_.FullName }
Protect-SshPath "$config.new"
& "$bin\sshd.exe" -t -f "$config.new"
if ($LASTEXITCODE) { throw 'Invalid sshd configuration' }
Move-Item -Force "$config.new" $config
if (!(Test-Path 'HKLM:\SOFTWARE\OpenSSH')) {
    New-Item 'HKLM:\SOFTWARE\OpenSSH' | Out-Null
}
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell `
    -Value "$PSHOME\powershell.exe" -PropertyType String -Force | Out-Null
# The passt adapter may be classified as Public. Use a dedicated rule rather
# than depending on the profiles and address filters of the built-in rule.
$rule = 'Win11-SSH'
if (!(Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name $rule -DisplayName 'Windows VM SSH' -Direction Inbound `
        -Protocol TCP -LocalPort 22 -Profile Any -Action Allow | Out-Null
} else {
    Set-NetFirewallRule -Name $rule -Enabled True -Profile Any -Action Allow
}
Set-Service sshd -StartupType Automatic
try {
    Restart-Service sshd -ErrorAction Stop
    (Get-Service sshd).WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
} catch {
    sc.exe query sshd
    & "$bin\sshd.exe" -t -e
    foreach ($channel in 'OpenSSH/Operational','OpenSSH/Admin','System') {
        $filter = @{LogName=$channel; StartTime=(Get-Date).AddMinutes(-3)}
        if ($channel -eq 'System') { $filter.ProviderName = 'Service Control Manager' }
        Get-WinEvent -FilterHashtable $filter -MaxEvents 3 -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Host "$channel $($_.Id): $($_.Message)" }
    }
    throw
}
Get-NetTCPConnection -State Listen -LocalPort 22 | Format-Table LocalAddress,LocalPort,OwningProcess
Write-Host 'SSH service started. Compare this fingerprint when connecting:'
& "$bin\ssh-keygen.exe" -lf "$dir\ssh_host_ed25519_key.pub"
& "$PSScriptRoot\shares\map-drives.ps1"
