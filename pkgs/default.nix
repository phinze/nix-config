# Custom packages, that can be defined similarly to ones from nixpkgs
# You can build them using 'nix build .#example'
pkgs: rec {
  ccusage = pkgs.callPackage ./ccusage { };
  gwq = pkgs.callPackage ./gwq { };
  # Use unstable jujutsu so the reap script can read repos the user is
  # actively working in with their interactive jj (which is also unstable).
  # Version skew → "Failed to load the repo" errors → silent fail-open in
  # the bookmark/safety checks.
  dev-session-cleanup = pkgs.callPackage ./dev-session-cleanup.nix {
    inherit gwq;
    jujutsu = pkgs.unstable.jujutsu;
  };
  dev-host-cleanup = pkgs.callPackage ./dev-host-cleanup.nix { };
  git-trim = pkgs.callPackage ./git-trim.nix { inherit gwq; };
  ccometixline = pkgs.callPackage ./ccometixline.nix { };
  pageres-cli = pkgs.callPackage ./pageres-cli { };
  coderabbit = pkgs.callPackage ./coderabbit { };
  linearis = pkgs.callPackage ./linearis { };
  pi-mcp-adapter = pkgs.callPackage ./pi-mcp-adapter { };
  veans = pkgs.callPackage ./veans.nix { };
  linear-tui = pkgs.callPackage ./linear-tui.nix { };
  osc-copy = pkgs.callPackage ./osc-copy { };
  whoson = pkgs.callPackage ./whoson.nix { };
  rex-terminfo = pkgs.callPackage ./rex-terminfo { };
  plannotator = pkgs.callPackage ./plannotator.nix { };
  tgk = pkgs.callPackage ./tgk.nix { };
  # Needs Rust 1.99, newer than our stable pin has.
  tangled-cli = pkgs.callPackage ./tangled-cli.nix { inherit (pkgs.unstable) rustPlatform; };
}
