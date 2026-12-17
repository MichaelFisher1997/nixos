{ pkgs, lib, vars, ... }:
{
  imports = [
    ./hardware-configuration.nix

    ../../modules/profiles/desktop-base.nix
    ../../modules/core/boot-systemd-boot.nix
    ../../modules/core/boot.nix
    ../../modules/hardware/gpu-amd.nix
    ../../modules/virtualization/windows.nix
  ];

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # Give Windows a named game folder without exposing the rest of the Wine prefix.
  systemd.mounts = [{
    what = "/home/${vars.user.name}/Games/sims-4/drive_c/Games/The Sims 4 Royalty and Legacy";
    where = "/run/win11/game/SIMS";
    type = "none";
    options = "bind";
    wantedBy = [ "multi-user.target" ];
    before = [ "win11-define.service" ];
  }];

  windowsVM = {
    enable = true;
    memoryGB = 8;
    virtio = true;
    nfsDrive = "N";
    # One hardware thread per physical Ryzen core, avoiding SMT siblings.
    cpuPins = [ 2 3 4 5 6 7 ];
    mounts = [
      { path = "/mnt/ssd2/sims"; drive = "S"; }
      { path = "/home/${vars.user.name}/Games/sims-4/drive_c/users/steamuser/Documents/Electronic Arts/The Sims 4"; drive = "T"; }
      { path = "/run/win11/game"; drive = "G"; }
    ];
  };

  environment.systemPackages = [ pkgs.amdgpu_top ];
}
