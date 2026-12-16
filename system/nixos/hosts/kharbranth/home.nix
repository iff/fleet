{ pkgs, self, ... }:

let
  switch = pkgs.writeScriptBin "switch" ''
    #!/usr/bin/env zsh
    set -eu -o pipefail

    nixos-rebuild switch --sudo --flake .
  '';

  # widelands-2k = pkgs.writeScriptBin "widelands-2k" ''
  #   #!${pkgs.zsh}/bin/zsh
  #   set -eu -o pipefail
  #   xrandr --output DP-0 --mode 1920x1080 --rate 160
  #   function TRAPEXIT {
  #       xrandr --output DP-0 --mode 3840x2160 --rate 160
  #   }
  #   widelands --fullscreen
  # '';
in
{
  home.packages = with pkgs; [
    geeqie
    ghostty
    google-chrome
    # neovide
    perf
    protonmail-desktop
    samply
    spotify
    transmission_4-gtk
    vlc
    self.packages.${pkgs.stdenv.hostPlatform.system}.lumo-code
    self.packages.${pkgs.stdenv.hostPlatform.system}.roam-research
    # zed-editor
    #
    switch
    #
    cudaPackages.cudatoolkit
    # games
    # beyond-all-reason
    # widelands
    # widelands-2k
  ];

  dots = {
    alacritty = {
      enable = true;
      decorations = "None";
      # for dwm 12, 13 for wayland
      font_size = 12.0;
      # font_normal = "ZedMono Nerd Font";
      font_normal = "IosevkaTerm Nerd Font Mono";
      theme = "nordfox";
      # theme = "everforest_dark_medium";
    };
    helix.enable = true;
    firefox.enable = true;
    zed.enable = false;
  };
}
