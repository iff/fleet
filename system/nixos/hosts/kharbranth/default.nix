{
  config,
  inputs,
  pkgs,
  user,
  lib,
  self,
  ...
}:

let
  # the secret must never end up in the store or a vm share, vms can read both
  cacheSecretDir = "/var/lib/harmonia-key";
  # shared read-only with the vms so they trust the cache's key
  cachePublicDir = "/var/lib/harmonia-public";
in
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

  # binary cache of the host store for the microvms; bound to loopback only
  services.harmonia.cache = {
    enable = true;
    signKeyPaths = [ "${cacheSecretDir}/secret" ];
    settings.bind = "127.0.0.1:5000";
  };

  systemd.services.harmonia = {
    requires = [ "harmonia-keygen.service" ];
    after = [ "harmonia-keygen.service" ];
  };

  systemd.services.harmonia-keygen = {
    description = "generate the harmonia signing key outside the nix store";
    wantedBy = [ "multi-user.target" ];
    path = [ config.nix.package ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      if [ ! -f ${cacheSecretDir}/secret ]; then
        nix-store --generate-binary-cache-key ${config.networking.hostName}-harmonia-1 \
          ${cacheSecretDir}/secret ${cacheSecretDir}/public
      fi
      echo "extra-trusted-public-keys = $(cat ${cacheSecretDir}/public)" \
        > ${cachePublicDir}/trusted-key.conf
      chmod 0644 ${cachePublicDir}/trusted-key.conf
    '';
  };

  systemd.tmpfiles.rules = [
    "d ${cacheSecretDir} 0700 root root - -"
    "d ${cachePublicDir} 0755 root root - -"
  ];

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
    dix last || echo "No previous nixos generation found"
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
