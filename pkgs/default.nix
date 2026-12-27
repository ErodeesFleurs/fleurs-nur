pkgs:

let
  inherit (pkgs) lib;
  # Overlay keys must be known before callPackage can resolve dependencies.
  # Read platform constraints without forcing a derivation or its meta.
  available = name: type:
    let
      dir = ./. + "/${name}";
      platforms = dir + "/platforms.nix";
    in
    type == "directory"
    && builtins.pathExists (dir + "/default.nix")
    && (
      !builtins.pathExists platforms
      || lib.meta.availableOn pkgs.stdenv.hostPlatform { meta.platforms = import platforms; }
    );
  packages = lib.filterAttrs available (builtins.readDir ./.);
in
lib.mapAttrs (name: _: pkgs.callPackage (./. + "/${name}") { }) packages
