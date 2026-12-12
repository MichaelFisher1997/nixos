{
  hostName = "hyprtop";

  nfs = {
    server = "100.105.0.115";
    exportPath = "/BigNAS";
  };

  user = {
    name = "micqdf";
    description = "micqdf";
    groups = [ "networkmanager" "wheel" "docker" "input" "video" "render" ];
  };

  desktop = {
    gnome = {
      videoDrivers = [ "modesetting" ];
    };
  };

  system = {
    cpuFreqGovernor = "powersave";
  };

  boot = {
    grub = {
      device = "/dev/nvme0n1";
      useOSProber = false;
    };
  };
}
