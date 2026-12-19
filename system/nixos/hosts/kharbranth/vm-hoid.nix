{
  config,
  inputs,
  pkgs,
  user,
  self,
  ...
}:

let
  hostTimeZone = config.time.timeZone;
  # host binary cache, see harmonia in default.nix
  cachePublicDir = "/var/lib/harmonia-public";
  cacheKeyMount = "/run/host-cache-key";
  # qemu user networking maps 10.0.2.2 to the host's loopback
  cacheUrl = "http://10.0.2.2:5000";
  name = "hoid";
  cid = 3;
  hostDir = "/home/${user}/agents/${name}";
  guestUser = "agent";
  # must equal the host users uid since virtiofs passes ownership through unchanged
  guestUid = 1000;
  guestHome = "/home/${guestUser}";
  unit = "microvm@${name}.service";
  storeImage = "/var/lib/microvms/${name}/nix-store-overlay.img";

  sshTarget = "${guestUser}@vsock/${toString cid}";

  ensureRunning = ''
    if ! systemctl is-active --quiet ${unit}; then
      echo "starting ${name}..." >&2
      systemctl start ${unit}
    fi

    attempts=0
    until ssh -o ConnectTimeout=2 -o LogLevel=ERROR ${sshTarget} true 2>/dev/null; do
      attempts=$((attempts + 1))
      if (( attempts >= 60 )); then
        echo "${name}: ssh not reachable after 60s, see journalctl -u ${unit}" >&2
        exit 1
      fi
      sleep 1
    done
  '';

  attach = pkgs.writeShellApplication {
    name = "${name}-attach";
    runtimeInputs = [
      pkgs.openssh
      pkgs.systemd
    ];
    text = ''
      repo=''${1:-}
      workspace="${hostDir}/workspace"
      if [[ -z $repo || ! -d $workspace/$repo ]]; then
        if [[ -z $repo ]]; then
          echo "usage: ${name} attach <repo>" >&2
        else
          echo "${name} attach: no repo '$repo' in $workspace" >&2
        fi
        shopt -s nullglob
        available=("$workspace"/*/)
        available=("''${available[@]%/}")
        echo "available: ''${available[*]##*/}" >&2
        exit 1
      fi

      ${ensureRunning}

      # tm names the session after the repo and sets nd_env when there is a .nd
      exec ssh -t -o LogLevel=ERROR ${sshTarget} "cd /workspace/$(printf %q "$repo") && tm"
    '';
  };

  clone = pkgs.writeShellApplication {
    name = "${name}-clone";
    runtimeInputs = [
      pkgs.jujutsu
      pkgs.git
      pkgs.gawk
    ];
    text = ''
      fail() {
        echo "${name} clone: $*" >&2
        exit 1
      }

      task=''${1:-}
      revision=''${2:-@}
      [[ -n $task ]] || fail "usage: ${name} clone <task> [revision, default @]"
      bookmark="agent/$task"

      gitdir=$(jj git root 2>/dev/null) || fail "not inside a jj repo"
      # without --ignore-working-copy so that @ includes the latest edits
      commit=$(jj log -r "$revision" --no-graph -T 'commit_id ++ "\n"') || fail "cannot resolve '$revision'"
      [[ $commit =~ ^[0-9a-f]+$ ]] || fail "'$revision' must resolve to exactly one commit"
      # derive the repo name from the git dir so secondary workspaces map to the same clone
      repodir=''${gitdir%/.git}
      repodir=''${repodir%/.jj/repo/store/git}
      repo=$(basename "$repodir")
      clone="${hostDir}/workspace/$repo"

      fresh=false
      if [[ -e $clone ]]; then
        origin=$(jj -R "$clone" --ignore-working-copy git remote list | awk '$1 == "origin" { print $2 }')
        [[ $origin == "$gitdir" ]] || fail "$clone exists but is a clone of '$origin'"
        # the agent may be working in this clone, so never snapshot or update its working copy
        jj -R "$clone" --ignore-working-copy git fetch --remote origin
      else
        jj git clone --colocate "$gitdir" "$clone"
        fresh=true
      fi

      # git fetch would silently move an existing branch, so refuse explicitly
      if git -C "$clone" show-ref --verify --quiet "refs/heads/$bookmark"; then
        fail "bookmark $bookmark already exists in $clone"
      fi
      # fetching by commit id works even if the commit is not on any bookmark (e.g. @)
      git -C "$clone" fetch --quiet origin "$commit:refs/heads/$bookmark"
      jj -R "$clone" --ignore-working-copy git import

      # nobody works in a fresh clone yet, so it is safe to move its working copy
      if [[ $fresh == true ]]; then
        jj -R "$clone" new "$bookmark"
      fi

      existing=$(jj --ignore-working-copy git remote list | awk '$1 == "${name}" { print $2 }')
      if [[ -z $existing ]]; then
        jj --ignore-working-copy git remote add ${name} "$clone"
        jj --ignore-working-copy config set --repo remotes.${name}.fetch-bookmarks 'agent/*'
      elif [[ $existing != "$clone" ]]; then
        echo "${name} clone: warning: remote '${name}' points at $existing, not $clone" >&2
      fi

      echo "clone:    $clone"
      echo "bookmark: $bookmark (at $revision, ''${commit:0:12})"
      if [[ $fresh == true ]]; then
        echo "in ${name}: cd /workspace/$repo (already on top of $bookmark)"
      else
        echo "in ${name}: cd /workspace/$repo && jj new $bookmark"
      fi
      echo "collect:  jj git fetch --remote ${name}"
    '';
  };

  dispatch = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [
      pkgs.openssh
      pkgs.systemd
      attach
      clone
    ];
    text = ''
      if (( $# == 0 )); then
        ${ensureRunning}
        exec ssh -t -o LogLevel=ERROR ${sshTarget} "cd /workspace && exec zsh -l"
      fi

      command=$1
      shift
      if type -P "${name}-$command" >/dev/null; then
        exec "${name}-$command" "$@"
      fi

      echo "${name}: unknown command '$command'" >&2
      shopt -s nullglob
      IFS=: read -ra directories <<< "$PATH"
      available=$(
        for directory in "''${directories[@]}"; do
          for found in "$directory/${name}-"*; do
            [[ -x $found ]] && basename "$found"
          done
        done | sort -u | sed 's/^${name}-//' | tr '\n' ' '
      )
      echo "available: $available" >&2
      exit 1
    '';
  };
in
{
  microvm.vms.${name} = {
    autostart = false;
    specialArgs = { inherit inputs; };

    config = {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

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

        writableStoreOverlay = "/nix/.rw-store";

        # on tmpfs the overlay and builds would be capped at half the vm's ram;
        # the image is sparse and deleted on every start (see preStart below)
        volumes = [
          {
            image = storeImage;
            mountPoint = "/nix/.rw-store";
            size = 102400;
          }
        ];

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
          {
            proto = "virtiofs";
            tag = "lumo";
            source = "${hostDir}/lumo";
            mountPoint = "${guestHome}/.lumo";
          }
          {
            proto = "virtiofs";
            tag = "cache-key";
            source = cachePublicDir;
            mountPoint = cacheKeyMount;
            readOnly = true;
          }
        ];
      };

      networking.hostName = name;
      time.timeZone = hostTimeZone;

      nix = {
        settings = {
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          # the guest db does not know the host's paths; without the host cache, guest nix
          # deletes them from the overlay (whiteouts) and rebuilds them
          extra-substituters = [
            "${cacheUrl}?priority=10"
            "https://iff-dotfiles.cachix.org"
          ];
          extra-trusted-public-keys = [
            "iff-dotfiles.cachix.org-1:9PzCJ44z3MuyvrvjkbbMWCDl5Rrf9nt3OZHq446Wn58="
          ];
        };
        # the host cache key is generated on the host at runtime, so it cannot be part of
        # the eval; `!include` silently skips the file if it is missing
        extraOptions = ''
          !include ${cacheKeyMount}/trusted-key.conf
        '';
        # the default build dir is on the tmpfs root, which is too small for e.g. rust toolchains
        settings.build-dir = "/nix/.rw-store/builds";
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
          shell = pkgs.zsh;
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

      systemd.tmpfiles.rules = [ "d /nix/.rw-store/builds 0755 root root -" ];

      programs.zsh.enable = true;

      # ssh carries the host terminal's TERM (alacritty, ghostty, ...) into the guest
      environment.enableAllTerminfo = true;

      # only the shell and tmux modules, not the full host home (desktop apps, keys, ...)
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        extraSpecialArgs = { inherit inputs; };
        users.${guestUser} = {
          imports = [
            ../../../../home/modules/shell
            ../../../../home/modules/programs/tmux.nix
          ];
          # red so it is obvious when a tmux session runs inside the vm
          dots.tmux.accent = "#bf616a";
          home.stateVersion = "26.11";
        };
      };

      environment.systemPackages = [
        pkgs.claude-code
        self.packages.${pkgs.stdenv.hostPlatform.system}.lumo-code
        pkgs.jujutsu
        inputs.nd.packages.${pkgs.stdenv.hostPlatform.system}.default
        # used by the zsh config
        pkgs.eza
        pkgs.fd
        pkgs.fzf
      ];

      environment.variables = {
        # persist ~/.claude.json
        CLAUDE_CONFIG_DIR = "${guestHome}/.claude";
        JJ_CONFIG = "${../../../../home/modules/programs/jujutsu-config.toml}";
      };

      system.stateVersion = "26.11";
    };
  };

  environment.systemPackages = [
    dispatch
    attach
    clone
  ];

  # start every boot with an empty writable store, like the tmpfs did before
  systemd.services."microvm@${name}".preStart = ''
    rm -f ${storeImage}
  '';

  # the cache-key share must exist before virtiofsd exports it
  systemd.services."microvm-virtiofsd@${name}" = {
    requires = [ "harmonia-keygen.service" ];
    after = [ "harmonia-keygen.service" ];
  };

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
    "d ${hostDir}/lumo 0700 ${user} users - -"
  ];
}
