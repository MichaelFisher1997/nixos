#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$key = (Get-Content -Raw "$PSScriptRoot\win11.pub").Trim()
if ($key -notmatch '^ssh-ed25519 [A-Za-z0-9+/=]+$') { throw 'Invalid VM public key' }

$capability = 'OpenSSH.Server~~~~0.0.1.0'
if ((Get-WindowsCapability -Online -Name $capability).State -ne 'Installed') {
    Add-WindowsCapability -Online -Name $capability | Out-Null
}
$bin = "$env:SystemRoot\System32\OpenSSH"
$dir = "$env:ProgramData\ssh"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$authorized = "$dir\win11_authorized_keys"
Set-Content -Encoding ascii -Path $authorized -Value $key
icacls.exe $authorized /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F'
if ($LASTEXITCODE) { throw 'Unable to secure authorized keys' }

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
& "$bin\sshd.exe" -t -f "$config.new"
if ($LASTEXITCODE) { throw 'Invalid sshd configuration' }
Move-Item -Force "$config.new" $config
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell `
    -Value "$PSHOME\powershell.exe" -PropertyType String -Force | Out-Null
$rule = 'OpenSSH-Server-In-TCP'
if (Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue) {
    Enable-NetFirewallRule -Name $rule
} else {
    New-NetFirewallRule -Name $rule -DisplayName 'Windows SSH' -Direction Inbound `
        -Protocol TCP -LocalPort 22 -Action Allow | Out-Null
}
Set-Service sshd -StartupType Automatic
Restart-Service sshd
& "$bin\ssh-keygen.exe" -lf "$dir\ssh_host_ed25519_key.pub"
