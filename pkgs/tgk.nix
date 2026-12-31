{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  libdrm,
  libpulseaudio,
  pipewire,
  vulkan-loader,
}:
# tgk's `tg`, which draws web pages, charts and images in the terminal over the
# kitty graphics protocol. The prebuilt release rather than a source build: it
# bundles its own Ladybird, and `tg` finds it at ../libexec/tgk/runtime, so the
# two directories have to stay siblings.
stdenv.mkDerivation (finalAttrs: {
  pname = "tgk";
  version = "0.2.0";

  src = fetchurl {
    url = "https://github.com/terminal-graphics/tgk/releases/download/v${finalAttrs.version}/tgk-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-suyQ9np/uhj7T3GBMzTTbY6gcHJoaPLRoVwEE6rJoCo=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  # Everything else ships in the runtime's own lib directory.
  buildInputs = [
    libdrm
    libpulseaudio
    pipewire
    stdenv.cc.cc.lib
    vulkan-loader
  ];
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r bin libexec $out/
    runHook postInstall
  '';

  # Starts the bundled browser too, so a library missing after a bump fails
  # here. Runs after fixup, since that's when the binaries are patched.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME=$TMPDIR
    $out/bin/tg --version | grep -F ${finalAttrs.version}
    $out/bin/tg --runtime
    runHook postInstallCheck
  '';

  meta = {
    description = "Web pages, charts and images drawn in the terminal";
    homepage = "https://tgk.dev";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "tg";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
