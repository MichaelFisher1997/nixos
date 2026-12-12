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

  windowsVM = {
    enable = true;
    memoryGB = 8;
    mounts = [
      { path = "/mnt/ssd2/sims"; drive = "S"; }
    ];
  };

  environment.systemPackages = [ pkgs.amdgpu_top ];
}
