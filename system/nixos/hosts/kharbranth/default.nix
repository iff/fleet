{
  inputs,
  pkgs,
  user,
  lib,
  self,
  ...
}:

{
  imports = [
    ./hardware.nix
    inputs.microvm.nixosModules.host
    ./vm-hoid.nix
  ];

  # man db
  documentation.man.cache.enable = true;
  documentation.dev.enable = true;

  # TODO causing issues with DHCP often restarting loosing connection
  # networking.interfaces.enp0s31f6.useDHCP = true;
  networking.interfaces.eno1.wakeOnLan.enable = true;

  programs.steam = {
    enable = true;
    protontricks.enable = true;
    gamescopeSession.enable = true;
  };

  services.tailscale.enable = true;

  services.ntopng = {
    enable = false;
    httpPort = 3000;
    # "any" (default) monitors every interface incl. tailscale0;
    # pin to the LAN NIC to cut overhead:
    interfaces = [ "eno1" ];
    extraConfig = ''
      --local-networks=192.168.0.0/16,100.64.0.0/10
      --dns-mode=1
    '';
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # services.sshguard = {
  #   enable = true;
  #   whitelist = [
  #     "100.64.0.0/10" # tailscale
  #     "192.168.0.0/16" # local network
  #   ];
  #   attack_threshold = 20; # block after 2 failed attempts
  #   blocktime = 300;
  #   detection_time = 3600; # 1 hour detection window
  # };

  # zsa trackpad - setting speed and reverting direction
  services.libinput = {
    enable = true;
    touchpad = {
      naturalScrolling = true;
      accelSpeed = "1.0";
      accelProfile = "adaptive";
    };
  };

  services.dbus.implementation = "broker";

  virtualisation.docker.storageDriver = "btrfs";
  hardware.nvidia-container-toolkit.enable = true;

  # show dix diff after activation
  system.activationScripts.report-changes = ''
    PATH=$PATH:${
      lib.makeBinPath [
        pkgs.dix
        pkgs.nix
      ]
    }
    dix $(find /nix/var/nix/profiles -name "system-*-link" -type l | sort -V | tail -2) || echo "No previous nixos generation found"
  '';

  home-manager.users."${user}" = self.lib.mkUserHome { config = ./home.nix; };

  dots = {
    profiles = {
      desktop = {
        enable = true;
        wm = [
          "dwm"
          # "niri"
          # "river"
        ];
        enableWaylandOverrides = false;
      };
    };
  };
}
