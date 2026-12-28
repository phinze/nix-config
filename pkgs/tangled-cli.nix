{
  lib,
  stdenv,
  rustPlatform,
  fetchgit,
  installShellFiles,
}:
# Built from a pinned commit rather than taken from upstream's flake: that flake
# has over a dozen inputs, and a flake input would need tangled.org reachable
# just to evaluate this repo. A plain source is only fetched when it's built.
rustPlatform.buildRustPackage {
  pname = "tangled-cli";
  version = "0.1.0-unstable-2026-12-26";

  src = fetchgit {
    url = "https://tangled.org/tangled.org/core";
    rev = "4d1fb87b42000396ce073d156833e16be0e3e1bf";
    hash = "sha256-yR86Mj7d6ndY9E2UjYOA8SzAlpI13b4zlc8tecAZ1/s=";
  };

  cargoHash = "sha256-yShsi51B9VQENCf+36G6j2f0R3AE6blIj/BGAhN/PNE=";

  # rustc 1.99.0 overflows its default query depth on the SDK's async code.
  # Upstream builds with 1.99.1, so try dropping this once nixpkgs-unstable has
  # it.
  postPatch = ''
    sed -i '1i #![recursion_limit = "256"]' \
      "$cargoDepsCopy"/source-registry-0/tangled-sdk-*/src/lib.rs
  '';

  cargoBuildFlags = [
    "-p"
    "tangled-cli"
  ];
  dontCargoUseSystemLibs = true;
  doCheck = false;

  nativeBuildInputs = [ installShellFiles ];

  postInstall = lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    generate() { HOME=$TMPDIR "$out/bin/tangled" __generate "$@"; }
    for shell in bash zsh fish; do
      generate completions "$shell" completions
    done
    installShellCompletion --cmd tangled \
      --bash completions/tangled.bash \
      --zsh completions/_tangled \
      --fish completions/tangled.fish
    generate man man
    installManPage man/*
  '';

  meta = {
    description = "Work with Tangled repositories, issues and pull requests from the terminal";
    homepage = "https://tangled.org/tangled.org/core";
    license = lib.licenses.mit;
    mainProgram = "tangled";
  };
}
