{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  makeWrapper,
  alsa-lib,
  atk,
  cairo,
  cups,
  dbus,
  expat,
  gdk-pixbuf,
  glib,
  gtk3,
  libX11,
  libXScrnSaver,
  libXcomposite,
  libXcursor,
  libXdamage,
  libXext,
  libXfixes,
  libXi,
  libXrandr,
  libXrender,
  libXtst,
  libdrm,
  libpulseaudio,
  libxcb,
  libxkbcommon,
  libxshmfence,
  libGL,
  libgbm,
  nspr,
  nss,
  pango,
  udev,
}:

let
  version = "0.0.43";

  libPath = lib.makeLibraryPath [
    alsa-lib
    atk
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    glib
    gtk3
    libX11
    libXScrnSaver
    libXcomposite
    libXcursor
    libXdamage
    libXext
    libXfixes
    libXi
    libXrandr
    libXrender
    libXtst
    libdrm
    libpulseaudio
    libxcb
    libxkbcommon
    libxshmfence
    libgbm
    nspr
    nss
    pango
    stdenv.cc.cc
    udev
  ];
in
stdenv.mkDerivation {
  pname = "roam-research";
  inherit version;

  # upstream deletes old releases, latest in:
  # https://roam-electron-deploy.s3.us-east-2.amazonaws.com/latest-linux.yml
  src = fetchurl {
    url = "https://roam-electron-deploy.s3.us-east-2.amazonaws.com/roam-research_${version}_amd64.deb";
    hash = "sha256-NffRuPnyVBsdGd9ASMEV5vO9IvdnN+bVWE4g17JFDJU=";
  };

  nativeBuildInputs = [
    dpkg
    makeWrapper
  ];

  # autoPatchelfHook rewrites the bundled electron libraries too, which makes the binary
  # coredump; only the main executable gets its interpreter and rpath set
  dontPatchELF = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out"
    mv opt "$out/"
    mv usr/share "$out/"

    patchelf \
      --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" \
      --set-rpath "${libPath}:$out/opt/Roam Research:\$ORIGIN" \
      "$out/opt/Roam Research/roam-research"

    # libGL is dlopen'ed by the bundled libEGL.so, which does not inherit the executable's rpath
    makeWrapper "$out/opt/Roam Research/roam-research" "$out/bin/roam-research" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ libGL ]}"

    substituteInPlace "$out/share/applications/com.roam-research.desktop-app.desktop" \
      --replace-fail '"/opt/Roam Research/roam-research"' roam-research

    runHook postInstall
  '';

  meta = {
    description = "Note-taking tool for networked thought";
    homepage = "https://roamresearch.com/";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "roam-research";
  };
}
