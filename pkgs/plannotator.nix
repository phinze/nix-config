{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  makeWrapper,
  patchelf,
}:
# Plannotator, whose Inbox is where agents leave questions and work for Paul.
# The prebuilt release rather than a source build: it's one bun binary with the
# web app inside. Its installer is skipped on purpose, since it edits every
# agent's config it finds.
let
  version = "0.29.53";
  src = fetchFromGitHub {
    owner = "backnotprop";
    repo = "plannotator";
    tag = "v${version}";
    hash = "sha256-wkPWrG4Ky/ZHyLw51GXDHbw4nqqJFlbinbIgzCsD+U4=";
  };
in
stdenv.mkDerivation {
  pname = "plannotator";
  inherit version;

  src = fetchurl {
    url = "https://github.com/backnotprop/plannotator/releases/download/v${version}/plannotator-linux-x64.gz";
    hash = "sha256-SlAjX7NmPoSnnpYgogvbwyiAIWZgA2MaAyik9UilyK4=";
  };

  nativeBuildInputs = [
    makeWrapper
    patchelf
  ];
  dontUnpack = true;
  # bun finds its bundled app at the end of the file, so nothing may rewrite
  # the binary beyond the interpreter.
  dontStrip = true;
  dontPatchELF = true;

  # Nix owns the version and the agents' config, so the parts that would edit
  # either are off, as are the usage pings. Defaults, so a shell can override.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/libexec $out/bin
    gunzip -c $src > $out/libexec/plannotator
    chmod 755 $out/libexec/plannotator
    patchelf --set-interpreter ${stdenv.cc.bintools.dynamicLinker} $out/libexec/plannotator
    makeWrapper $out/libexec/plannotator $out/bin/plannotator \
      --set-default PLANNOTATOR_INBOX_CONNECT 0 \
      --set-default PLANNOTATOR_INBOX_NOTES 0 \
      --set-default PLANNOTATOR_UPDATE_CHECK 0 \
      --set-default NO_ANON_PING 1 \
      --set-default DO_NOT_TRACK 1 \
      --set-default PLANNOTATOR_INBOX_PORT 7298 \
      --set-default PLANNOTATOR_INBOX_TAILSCALE 1
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    HOME=$TMPDIR $out/bin/plannotator --version | grep -F ${version}
  '';

  # The Claude Code plugin from the same release. The plugin and the binary
  # talk to each other, so they move together.
  passthru.claudePlugin = "${src}/apps/hook";

  meta = {
    description = "Review surface and decision inbox for coding agents";
    homepage = "https://plannotator.ai";
    license = with lib.licenses; [
      mit
      asl20
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "plannotator";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
