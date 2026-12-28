{
  lib,
  stdenvNoCC,
  fetchurl,
}:

let
  version = "0.6.10";

  sources = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-zQKIMeeNK5t5ifMQeP5DzZoQXCLAWJJmvM8a/MwCukU=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-DmWHz7cbk24nz7knXd7cSFqT9bDF3fg8smqvkqf7EOY=";
    };
  };

  system = stdenvNoCC.hostPlatform.system;
  source = sources.${system} or (throw "lumo-code: unsupported system ${system}");
in
stdenvNoCC.mkDerivation {
  pname = "lumo-code";
  inherit version;

  src = fetchurl {
    url = "https://lumo.protondownload.com/code/${version}/lumo-${source.target}.tar.gz";
    inherit (source) hash;
  };

  # the tarball holds a bare `lumo` binary at its root
  sourceRoot = ".";

  # prebuilt binaries (static musl binary on linux, system frameworks only on darwin), nothing to patch
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 lumo "$out/bin/lumo"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    "$out/bin/lumo" --version
  '';

  meta = {
    description = "Lumo Code, Proton's terminal coding agent";
    homepage = "https://proton.me/support/lumo-code-hub";
    mainProgram = "lumo";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
