{ config, lib, pkgs, vars, ... }:
let
  cfg = config.windowsVM;
  user = vars.user.name;
  dir = "/var/lib/libvirt/images/win11";
  disk = "${dir}/windows.qcow2";
  nfsScript = pkgs.writeText "mount-nfs.ps1" (lib.replaceStrings
    [ "@DRIVE@" "@EXPORT@" ]
    [ (if cfg.nfsDrive == null then "" else cfg.nfsDrive)
      (lib.replaceStrings [ "'" ] [ "''" ] "${vars.nfs.server}:${vars.nfs.exportPath}") ]
    (builtins.readFile ./mount-nfs.ps1));
  winfsp = pkgs.fetchurl {
    url = "https://github.com/winfsp/winfsp/releases/download/v2.2/winfsp-2.2.26323.msi";
    hash = "sha256-Ns4B+e7bvmhCt/tL7cedfU9xmD6KzraHe0agezMcfhk=";
  };
  shares = pkgs.runCommand "win11-shares" {} ''
    mkdir "$out"
    cd ${pkgs.virtio-win}/viofs/w11/amd64
    cp viofs.{inf,sys,cat} virtiofs.exe "$out/"
    cp ${winfsp} "$out/winfsp.msi"
    cp ${./map-drives.ps1} "$out/map-drives.ps1"
    cp ${nfsScript} "$out/mount-nfs.ps1"
    printf '%s\n' ${lib.escapeShellArgs (map (m: m.drive) cfg.mounts)} > "$out/drives.txt"
  '';
  # Keep guest writes owned by the desktop user, including SYSTEM writes.
  fsDaemon = pkgs.writeShellScript "win11-virtiofsd" ''
    set -eu
    uid=$(${pkgs.coreutils}/bin/id -u ${lib.escapeShellArg user})
    gid=$(${pkgs.coreutils}/bin/id -g ${lib.escapeShellArg user})
    exec ${pkgs.virtiofsd}/bin/virtiofsd \
      --translate-uid="squash-guest:0:$uid:4294967295" \
      --translate-gid="squash-guest:0:$gid:4294967295" "$@"
  '';
  drivers = pkgs.runCommand "win11-virtio-drivers" {} ''
    for driver in vioscsi NetKVM; do
      mkdir -p "$out/$driver"
      cd "${pkgs.virtio-win}/$driver/w11/amd64"
      cp *.inf *.cat *.sys "$out/$driver/"
    done
    cp ${pkgs.virtio-win}/NetKVM/w11/amd64/*.exe "$out/NetKVM/"
  '';
  sshInstaller = pkgs.fetchurl {
    url = "https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.4.0.0p1-Preview/OpenSSH-Win64-v10.4.0.0.msi";
    hash = "sha256-eI2GQ0ZKAetjZAov10b57SPRBrWpAaNfiNyM1A5Eask=";
  };
  glassPython = pkgs.python3.withPackages (p: [ p.libvirt ]);
  glass = pkgs.looking-glass-client.overrideAttrs (old: {
    # SPICE is intentional: don't cover it with B7's missing-host dialog.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/main.c \
        --replace-fail 'if (waitCount == 30)' 'if (false)'
    '';
  });
  domain = pkgs.writeText "win11.xml" ''
    <domain type="kvm">
      <name>win11</name>
      <uuid>ff08217b-56e5-4c88-ba49-5edf3bdadf03</uuid>
      <memory unit="GiB">${toString cfg.memoryGB}</memory>
      ${lib.optionalString (cfg.mounts != []) ''
        <memoryBacking><source type="memfd"/><access mode="shared"/></memoryBacking>
      ''}
      <vcpu>${toString cfg.cores}</vcpu>
      ${lib.optionalString (cfg.cpuPins != []) ''
        <cputune>
          ${lib.concatImapStringsSep "\n" (i: cpu:
            ''<vcpupin vcpu="${toString (i - 1)}" cpuset="${toString cpu}"/>''
          ) cfg.cpuPins}
        </cputune>
      ''}
      <os firmware="efi">
        <type arch="x86_64" machine="q35">hvm</type>
        <firmware>
          <feature enabled="yes" name="secure-boot"/>
        </firmware>
        <boot dev="hd"/><boot dev="cdrom"/>
      </os>
      <features>
        <acpi/><apic/><smm state="on"/>
        <!-- Let Windows use KVM's Hyper-V interrupt and timer interfaces. -->
        <hyperv mode="custom">
          <relaxed state="on"/>
          <vapic state="on"/>
          <spinlocks state="on" retries="8191"/>
          <vpindex state="on"/>
          <synic state="on"/>
          <stimer state="on"/>
        </hyperv>
      </features>
      <cpu mode="host-passthrough">
        <topology sockets="1" cores="${toString cfg.cores}" threads="1"/>
      </cpu>
      <clock offset="localtime">
        <timer name="hypervclock" present="yes"/>
      </clock>
      <devices>
        ${lib.concatMapStringsSep "\n" (m: ''
          <filesystem type="mount" accessmode="passthrough">
            <driver type="virtiofs"/>
            <binary path="${fsDaemon}"/>
            <source dir="${lib.escapeXML m.path}"/>
            <target dir="win11-${m.drive}"/>
          </filesystem>
        '') cfg.mounts}
        <!-- Keep this controller present in SATA mode for driver staging. -->
        <controller type="scsi" index="0" model="virtio-scsi"/>
        <disk type="file" device="disk">
          <driver name="qemu" type="qcow2"/>
          <source file="${disk}"/><target dev="sda" bus="${if cfg.virtio then "scsi" else "sata"}"/>
        </disk>
        <disk type="file" device="cdrom">
          <target dev="sdb" bus="sata"/><readonly/>
        </disk>
        <disk type="file" device="cdrom">
          <target dev="sdc" bus="sata"/><readonly/>
        </disk>
        <disk type="file" device="cdrom">
          <source file="${dir}/ssh.iso"/>
          <target dev="sdd" bus="sata"/><readonly/>
        </disk>
        <interface type="user">
          <mac address="52:54:00:ae:31:11"/>
          <model type="${if cfg.virtio then "virtio" else "e1000e"}"/>
          <backend type="passt"/>
          <portForward proto="tcp" address="127.0.0.1">
            <range start="13389" to="3389"/>
            <range start="12222" to="22"/>
          </portForward>
        </interface>
        <tpm model="tpm-crb"><backend type="emulator" version="2.0"/></tpm>
        <input type="tablet" bus="usb"/>
        <graphics type="spice"><listen type="none"/></graphics>
        <sound model="ich9">
          <codec type="output"/>
          <audio id="1"/>
        </sound>
        <audio id="1" type="spice"/>
        <channel type="spicevmc"><target type="virtio" name="com.redhat.spice.0"/></channel>
        <video><model type="vga"/></video>
      </devices>
    </domain>
  '';
  # Microsoft Windows 11 26H2 x64, English International and English (US).
  isoHashes = {
    en-GB = "7e3f373bd3c2321b5d5125dfcf718dfbf1a0abc50a267118669951890df98a5d";
    en-US = "bd4307df32bc8af33b39ccecb1174aeb345386630f89a2b86c7a4e36b55ea650";
  };
  isoStore = pkgs.writeShellApplication {
    name = "win11-store-iso";
    runtimeInputs = [ pkgs.coreutils pkgs.qemu pkgs.jq ];
    text = ''
      cd ${dir}
      if [[ $1 == install-locale ]]; then
        if ! qemu-img map -f qcow2 --output=json windows.qcow2 | jq -e 'length > 0 and all(.[]; .zero == true)' >/dev/null; then
          echo "Installation requires a blank, offline VM disk. Use win11 console to resume." >&2
          exit 1
        fi
        cat windows.locale
        exit
      fi
      verify() {
        local digest
        digest=$(sha256sum "$1") || return 1
        case "''${digest%% *}" in
          ${lib.concatStringsSep "\n" (lib.mapAttrsToList (locale: hash: "${hash}) echo ${locale} > windows.locale ;;") isoHashes)}
          *) return 1 ;;
        esac
      }
      if [[ $1 == check ]]; then
        [[ -f windows.iso ]] && verify windows.iso
        exit
      fi
      tmp=$(mktemp windows.iso.XXXXXXXX)
      trap 'rm -f "$tmp"' EXIT
      cat > "$tmp"
      verify "$tmp" || { echo "Windows ISO checksum mismatch; installation stopped." >&2; exit 1; }
      chgrp qemu-libvirtd "$tmp"
      chmod 0640 "$tmp"
      mv -T "$tmp" windows.iso
    '';
  };
  rdpPassword = pkgs.writeShellApplication {
    name = "win11-rdp-password";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      cd ${dir}
      umask 077
      case "$1" in
        read)
          if [[ -f rdp-password ]]; then cat rdp-password; else cat password; fi ;;
        save)
          tmp=$(mktemp .rdp-password.XXXXXXXX)
          cat > "$tmp"
          mv -T "$tmp" rdp-password ;;
        *) exit 1 ;;
      esac
    '';
  };
  changePassword = pkgs.writeText "change-password.ps1" ''
    $ErrorActionPreference = 'Stop'
    try {
      function ReadPassword {
        [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))
      }
      $old = ReadPassword
      $new = ReadPassword
      $account = [ADSI]"WinNT://$env:COMPUTERNAME/$env:USERNAME,user"
      $account.psbase.Invoke('ChangePassword', @($old, $new))
      exit 0
    } catch {
      [Console]::Error.WriteLine('Windows rejected the password change. Check the current password and password policy.')
      exit 1
    }
  '';
  client = pkgs.writeShellApplication {
    name = "win11";
    runtimeInputs = with pkgs; [ libvirt virt-viewer freerdp coreutils curl xdg-utils openssh glibc.bin ];
    text = ''
      export LIBVIRT_DEFAULT_URI=qemu:///system LC_ALL=C
      prepare_iso() {
        local store=${isoStore}/bin/win11-store-iso
        local page=https://www.microsoft.com/en-gb/software-download/windows11
        local source
        sudo -v
        if sudo "$store" check; then
          echo "Verified cached Windows ISO."
          return
        fi
        for source in "$HOME"/Downloads/Win11*English*x64*.iso "$HOME"/Downloads/Windows11_Client_x64_en-*.iso; do
          # Open the user's file without root privileges.
          # shellcheck disable=SC2024
          if [[ -f $source ]] && sudo "$store" import < "$source"; then return; fi
        done
        echo "Select Windows 11 x64, English or English International, then copy the 64-bit download link:"
        echo "$page"
        xdg-open "$page" || true
        read -rs -p "Microsoft download URL (hidden): " source
        echo
        case "$source" in
          https://software.download.prss.microsoft.com/*|https://software-download.microsoft.com/*) ;;
          *) echo "Expected a direct Microsoft ISO link." >&2; exit 1 ;;
        esac
        sudo -v
        [[ $source != *'"'* && $source != *\\* && $source != *[[:space:]]* ]] || exit 1
        printf 'url = "%s"\n' "$source" | curl --disable --fail --location --proto '=https' \
          --progress-bar --config - | sudo -n "$store" import
      }
      start() {
        if [[ $(virsh domstate win11) == "shut off" ]]; then
          virsh start win11
        fi
      }
      case "''${1:-desktop}" in
        drivers|shares)
          script='\virtio.ps1'
          if [[ $1 == shares ]]; then script='\shares\map-drives.ps1'; fi
          ssh -T -o BatchMode=yes win11 '
            $ErrorActionPreference = "Stop"
            $cd = Get-Volume -FileSystemLabel WIN11_SSH
            powershell.exe -NoProfile -ExecutionPolicy Bypass -File ($cd.DriveLetter + ":'"$script"'")
            exit $LASTEXITCODE
          ' ;;
        passwd)
          store=${rdpPassword}/bin/win11-rdp-password
          ssh -o ConnectTimeout=8 -o BatchMode=yes win11 whoami || {
            echo "Start Windows and verify ssh win11 first. Run ssh.cmd as administrator on WIN11_SSH if needed." >&2
            exit 1
          }
          sudo -v
          IFS= read -rs -p "New Windows password: " new
          echo
          IFS= read -rs -p "Confirm Windows password: " confirm
          echo
          [[ -n $new && $new == "$confirm" ]] || { echo "Empty or mismatched passwords." >&2; exit 1; }
          unset confirm
          command=$(iconv -f UTF-8 -t UTF-16LE ${changePassword} | base64 -w0)
          old=$(sudo -n "$store" read)
          {
            printf %s "$old" | base64 -w0
            echo
            printf %s "$new" | base64 -w0
            echo
          } | ssh -T -o BatchMode=yes win11 "powershell.exe -NoProfile -NonInteractive -EncodedCommand $command"
          printf '%s\n' "$new" | sudo "$store" save
          unset old new
          echo "Windows password and automatic RDP login updated." ;;
        on|start) start ;;
        status) virsh dominfo win11 ;;
        off|stop)
          if [[ $(virsh domstate win11) != "shut off" ]]; then
            virsh shutdown win11
          fi ;;
        download) prepare_iso ;;
        install)
          [[ $(virsh domstate win11) == "shut off" ]] || exit 1
          prepare_iso
          locale=$(sudo ${isoStore}/bin/win11-store-iso install-locale)
          virsh define --validate ${domain}
          virsh change-media win11 sdb ${dir}/windows.iso --insert --config
          virsh change-media win11 sdc "${dir}/setup-$locale.iso" --insert --config
          start
          # Leave the media in the live VM only, through setup's guest reboots.
          virsh define --validate ${domain}
          # Answer the DVD boot prompt on the first boot only.
          for _ in {1..10}; do
            sleep 1
            virsh send-key win11 KEY_SPACE
          done
          exec virt-viewer --attach -c qemu:///system win11 ;;
        console) start; exec virt-viewer --attach -c qemu:///system win11 ;;
        glass)
          start
          exec ${glassPython}/bin/python ${./glass.py} ${glass}/bin/looking-glass-client ;;
        desktop)
          ${lib.concatMapStringsSep "\n" (m: ''
            test -d ${lib.escapeShellArg m.path} || { echo "Missing drive ${m.drive}" >&2; exit 1; }
          '') cfg.mounts}
          start
          # passt accepts TCP before Windows boots. Wait for an RDP negotiation
          # response (X.224 connection confirm, RDP_NEG_RSP) before requesting sudo.
          deadline=$((SECONDS + 90))
          while (( SECONDS < deadline )); do
            # Expand reply inside the timeout child.
            # shellcheck disable=SC2016
            if timeout 3 ${pkgs.runtimeShell} -ec '
              exec 3<>/dev/tcp/127.0.0.1/13389
              printf "\x03\x00\x00\x13\x0e\xe0\x00\x00\x00\x00\x00\x01\x00\x08\x00\x03\x00\x00\x00" >&3
              reply=$(od -An -tx1 -N19 <&3)
              [[ $reply == *"03 00 00 13 0e d0 "*" 02 "*" 08 00 "* ]]
            ' 2>/dev/null; then
              # Pass the generated local account password over a pipe, never in argv.
              sudo -v
              sudo -n ${rdpPassword}/bin/win11-rdp-password read |
                xfreerdp /v:127.0.0.1:13389 /u:${user} /d:WIN11 /cert:tofu \
                /from-stdin:force '/auth-pkg-list:!kerberos' \
                /network:lan /gfx -wallpaper -menu-anims -window-drag \
                +dynamic-resolution /sound +clipboard
              exit 0
            fi
            sleep 1
          done
          echo "RDP unavailable; check win11 console" >&2; exit 1 ;;
        *) echo "win11 {on|off|status|desktop|console|glass|passwd|drivers|shares|download|install|start|stop}" >&2; exit 1 ;;
      esac
    '';
  };
in {
  options.windowsVM = with lib; {
    enable = mkEnableOption "Windows 11 guest";
    # For a pre-existing SATA installation, boot once with this off and run
    # `win11 drivers` before shutting down and enabling it. Also the fallback
    # for an older disk image. Fresh installs load drivers from the setup DVD.
    virtio = mkEnableOption "VirtIO SCSI and network";
    nfsDrive = mkOption {
      type = types.nullOr (types.strMatching "[G-Z]");
      default = null;
      description = "Windows drive letter for a direct mount of the host's NFS export.";
    };
    cores = mkOption { type = types.ints.between 2 64; default = 6; };
    cpuPins = mkOption {
      type = types.listOf types.ints.unsigned;
      default = [];
      description = "Host logical CPU for each vCPU in order; empty lets Linux schedule freely.";
    };
    memoryGB = mkOption { type = types.ints.between 4 512; default = 12; };
    diskGB = mkOption { type = types.ints.between 64 4096; default = 128; description = "Initial sparse disk capacity."; };
    mounts = mkOption {
      default = [];
      type = types.listOf (types.submodule {
        options = {
          path = mkOption { type = types.strMatching "/[^,\n]+"; };
          drive = mkOption { type = types.strMatching "[G-Z]"; };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = lib.allUnique ((map (m: m.drive) cfg.mounts) ++ lib.optional (cfg.nfsDrive != null) cfg.nfsDrive);
      message = "Windows drive letters must be unique";
    } {
      assertion = cfg.cpuPins == [] ||
        (lib.length cfg.cpuPins == cfg.cores && lib.allUnique cfg.cpuPins);
      message = "windowsVM.cpuPins must specify one distinct CPU per vCPU or be empty.";
    }];
    virtualisation.libvirtd = {
      enable = true;
      # Don't resume guests that were running when the host shut down.
      onBoot = "ignore";
      qemu = { runAsRoot = false; swtpm.enable = true; };
    };
    systemd.services.libvirtd.path = [ pkgs.passt ];
    users.users.${user}.extraGroups = [ "libvirtd" ];
    programs.ssh.extraConfig = lib.mkBefore ''
      Host win11
        HostName 127.0.0.1
        Port 12222
        User ${user}
        IdentityFile ~/.ssh/win11
        IdentitiesOnly yes
        PreferredAuthentications publickey
        HostKeyAlgorithms ssh-ed25519
      Host *
    '';
    environment.systemPackages = [
      client
      (pkgs.makeDesktopItem {
        name = "win11";
        desktopName = "Windows 11";
        exec = "win11 desktop";
        icon = "computer";
        terminal = true;
      })
    ];
    systemd.services.win11-define = {
      wantedBy = [ "multi-user.target" ];
      requires = [ "libvirtd.service" ];
      after = [ "libvirtd.service" ];
      serviceConfig = { Type = "oneshot"; RemainAfterExit = true; UMask = "0077"; };
      path = with pkgs; [ libvirt qemu openssl xorriso openssh util-linux ];
      script = ''
        install -d -m 0750 -g qemu-libvirtd ${dir}
        cd ${dir}
        if ! test -e windows.qcow2; then
          qemu-img create -f qcow2 windows.qcow2 ${toString cfg.diskGB}G
          chown qemu-libvirtd:qemu-libvirtd windows.qcow2
        fi
        if ! test -e password; then
          openssl rand -hex 18 > password
        fi
        setupVersion="${./Autounattend.xml}:${./debloat.ps1}:${drivers}:${user}"
        work=$(mktemp -d)
        trap 'rm -rf "$work"' EXIT
        # Keep private key material in the user's home, outside the Nix store.
        key=${lib.escapeShellArg config.users.users.${user}.home}/.ssh/win11
        runuser -u ${user} -- ${pkgs.runtimeShell} -ec '
          umask 077
          mkdir -p "$(dirname "$1")"
          if [[ ! -e $1 ]]; then ssh-keygen -q -t ed25519 -N "" -C win11 -f "$1"; fi
          ssh-keygen -y -P "" -f "$1"
        ' -- "$key" > "$work/public"
        mkdir "$work/ssh"
        cut -d " " -f1,2 "$work/public" > "$work/ssh/win11.pub"
        sed "s/@USER@/${user}/g" ${./ssh.ps1} > "$work/ssh/ssh.ps1"
        cp ${./ssh.cmd} "$work/ssh/ssh.cmd"
        cp ${sshInstaller} "$work/ssh/openssh.msi"
        cp -r ${drivers} "$work/ssh/drivers"
        cp ${./virtio.ps1} "$work/ssh/virtio.ps1"
        cp ${./debloat.ps1} "$work/ssh/debloat.ps1"
        cp -r ${shares} "$work/ssh/shares"
        xorriso -as mkisofs -J -V WIN11_SSH -o "$work/ssh.iso" "$work/ssh"
        install -m 0640 -g qemu-libvirtd "$work/ssh.iso" ssh.tmp
        mv ssh.tmp ssh.iso
        mkdir "$work/setup"
        # Setup discovers this folder even if WinPE assigns different DVD letters.
        cp -r ${drivers} "$work/setup/\$WinPEDriver\$"
        for locale in ${lib.concatStringsSep " " (builtins.attrNames isoHashes)}; do
          setup="setup-$locale.iso"
          if [[ -f $setup && $(cat "$setup.version" 2>/dev/null || true) == "$setupVersion" ]]; then continue; fi
          sed "s/@PASSWORD@/$(cat password)/g;s/@USER@/${user}/g;s/@LOCALE@/$locale/g" \
            ${./Autounattend.xml} > "$work/setup/Autounattend.xml"
          cp ${./debloat.ps1} "$work/setup/debloat.ps1"
          xorriso -as mkisofs -J -o setup.tmp "$work/setup"
          chown root:qemu-libvirtd setup.tmp
          chmod 0640 setup.tmp
          mv setup.tmp "$setup"
          echo "$setupVersion" > "$setup.version"
        done
        virsh -c qemu:///system define --validate ${domain}
        virsh -c qemu:///system autostart win11 --disable
      '';
    };
  };
}
