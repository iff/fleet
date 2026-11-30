{
  inputs,
  pkgs,
  user,
  ...
}:

let
  name = "hoid";
  cid = 3;
  hostDir = "/home/${user}/agents/${name}";
  guestUser = "agent";
  # must equal the host users uid since virtiofs passes ownership through unchanged
  guestUid = 1000;
  guestHome = "/home/${guestUser}";
  unit = "microvm@${name}.service";

  attach = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [
      pkgs.openssh
      pkgs.systemd
    ];
    text = ''
      if ! systemctl is-active --quiet ${unit}; then
        echo "starting ${name}..." >&2
        systemctl start ${unit}
      fi

      attempts=0
      until ssh -o ConnectTimeout=2 -o LogLevel=ERROR ${guestUser}@vsock/${toString cid} true 2>/dev/null; do
        attempts=$((attempts + 1))
        if (( attempts >= 60 )); then
          echo "${name}: ssh not reachable after 60s, see journalctl -u ${unit}" >&2
          exit 1
        fi
        sleep 1
      done

      exec ssh -t -o LogLevel=ERROR ${guestUser}@vsock/${toString cid} tmux new -A -s claude
    '';
  };
in
{
  microvm.vms.${name} = {
    autostart = false;
    specialArgs = { inherit inputs; };

    config = {
      microvm = {
        hypervisor = "qemu";
        vcpu = 8;
        mem = 16384;

        # SLIRP: outbound internet without any host bridge/NAT setup.
        # Note the guest can reach services listening on the host via the gateway address.
        interfaces = [
          {
            type = "user";
            id = "vm-${name}";
            mac = "02:00:00:00:00:0${toString cid}";
          }
        ];

        vsock.cid = cid;
        vsock.ssh.enable = true;

        # this lives on the guests tmpfs root and is gone on reboot
        writableStoreOverlay = "/nix/.rw-store";

        shares = [
          {
            proto = "virtiofs";
            tag = "ro-store";
            source = "/nix/store";
            mountPoint = "/nix/.ro-store";
            readOnly = true;
          }
          {
            proto = "virtiofs";
            tag = "workspace";
            source = "${hostDir}/workspace";
            mountPoint = "/workspace";
          }
          {
            proto = "virtiofs";
            tag = "claude";
            source = "${hostDir}/claude";
            mountPoint = "${guestHome}/.claude";
          }
        ];
      };

      networking.hostName = name;

      nix = {
        settings = {
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          extra-substituters = [ "https://iff-dotfiles.cachix.org" ];
          extra-trusted-public-keys = [
            "iff-dotfiles.cachix.org-1:9PzCJ44z3MuyvrvjkbbMWCDl5Rrf9nt3OZHq446Wn58="
          ];
        };
        # microvm.nix does not go through lib.nixosSystem, so nothing pins nixpkgs for us
        registry.nixpkgs.flake = inputs.nixpkgs;
        nixPath = [ "nixpkgs=flake:nixpkgs" ];
      };

      users = {
        mutableUsers = false;
        allowNoPasswordLogin = true;
        users.${guestUser} = {
          uid = guestUid;
          isNormalUser = true;
          home = guestHome;
          openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINFs8HLUsF8fZCWT5ETBcy67uA+J3x6FiwO3Qnyqxezk"
          ];
        };
      };

      services.openssh.settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "no";
      };

      programs.git = {
        enable = true;
        config.include.path = "${../../../../home/modules/programs/git-config}";
      };

      environment.systemPackages = [
        pkgs.claude-code
        pkgs.jujutsu
        pkgs.tmux
        inputs.nd.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];

      environment.variables = {
        # persist ~/.claude.json
        CLAUDE_CONFIG_DIR = "${guestHome}/.claude";
        JJ_CONFIG = "${../../../../home/modules/programs/jujutsu-config.toml}";
      };

      system.stateVersion = "26.11";
    };
  };

  environment.systemPackages = [ attach ];

  # allow script to start the VM without sudo
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "${unit}" &&
          subject.user == "${user}") {
        var verb = action.lookup("verb");
        if (verb == "start" || verb == "stop" || verb == "restart") {
          return polkit.Result.YES;
        }
      }
    });
  '';

  systemd.tmpfiles.rules = [
    "d /home/${user}/agents 0755 ${user} users - -"
    "d ${hostDir} 0755 ${user} users - -"
    "d ${hostDir}/workspace 0755 ${user} users - -"
    "d ${hostDir}/claude 0700 ${user} users - -"
  ];
}
