{ pkgs, fetchFromGitHub }:

let
  rev = "a1f68c4ed01d8e5e0179c015bc803806e38262b9";
  src = fetchFromGitHub {
    owner = "ErodeesFleurs";
    repo = "Asterbound";
    inherit rev;
    hash = "sha256-nAdkP9jHa7XS/dfXyVAAQFAYv2iRXzCU1GsC8vvU0Y4=";
  };
  dependencies = import "${src}/nix/dependencies.nix" { inherit pkgs; };
  # The engine inlines xxHash and requires these exact headers.
  xxhash = pkgs.xxhash.overrideAttrs (_: rec {
    version = "0.8.3";
    cmakeDir = "../cmake_unofficial";
    src = fetchFromGitHub {
      owner = "Cyan4973";
      repo = "xxHash";
      tag = "v${version}";
      hash = "sha256-h6kohM+NxvQ89R9NEXZcYBG2wPOuB4mcyPfofKrx9wQ=";
    };
  });
in
# Keep the compiler, static C++ dependencies, Lua patches and checks together.
# Replacing upstream's whole CMakeLists breaks its C++23/runtime contract.
(pkgs.callPackage "${src}/nix/asterbound.nix" {
  inherit src dependencies xxhash;
  stdenv = dependencies.stdenv;
  sourceIdentifier = builtins.substring 0 7 rev;
  steamSupport = pkgs.stdenv.hostPlatform.isx86_64;
}).overrideAttrs
  (old: {
    # Only the installed Vulkan regression uses installed fonts/shaders.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace source/test/CMakeLists.txt \
        --replace-fail \
'  target_compile_definitions(
    renderer_regression_tests
    PRIVATE "STAR_BUNDLED_FONTS=\"''${PROJECT_SOURCE_DIR}/../assets/asterbound\""
  )' \
'  target_compile_definitions(
    renderer_regression_tests
    PRIVATE "STAR_BUNDLED_FONTS=\"${placeholder "out"}/share/asterbound/assets/asterbound\""
  )'
    '';
    # Upstream exports every executable symbol. Its static mimalloc new operators
    # then interpose on Mesa/LLVM's libstdc++ without matching scalar deletes,
    # causing an invalid free during graphics driver initialization.
    env = (old.env or { }) // {
      NIX_LDFLAGS = (old.env.NIX_LDFLAGS or "") + " --exclude-libs=ALL";
    };
    # Only the final package installs game launchers. Do not leave the upstream
    # JSON-interpolating/shared-config scripts reachable through passthru.heavy.
    postInstall = (old.postInstall or "") + pkgs.lib.optionalString
      (old.passthru.withTests && old.passthru.guiSupport && pkgs.stdenv.hostPlatform.isLinux) ''
      # Upstream builds this native regression target but does not install it.
      install -m755 ../dist/renderer_regression_tests "$out/libexec/renderer_regression_tests"
    '' + ''
      rm "$out/bin/asterbound" "$out/bin/asterbound_server"
    '';
    meta =
      removeAttrs old.meta [ "mainProgram" ]
      // {
        homepage = "https://github.com/ErodeesFleurs/Asterbound";
      }
      // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
        # The GUI package now includes proprietary vendor runtimes.
        license = pkgs.lib.licenses.unfree;
      };
  })
