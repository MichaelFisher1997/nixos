# Redirected shares follow the current Nix configuration at each RDP logon.
if ($env:SESSIONNAME -notlike 'RDP-*') { exit }
Start-Sleep -Seconds 3
foreach ($code in 70..90) {
    $letter = [string][char]$code
    if (!(Get-PSDrive $letter -ErrorAction SilentlyContinue) -and (Test-Path "\\tsclient\$letter")) {
        net.exe use "${letter}:" "\\tsclient\$letter" /persistent:no
    }
}
