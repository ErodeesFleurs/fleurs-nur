{ pkgs, fetchFromGitHub, fetchurl }:

let
  rev = "5abb4bdc4faf4d995964570178e4e21ab7d2ff80";
  src = fetchFromGitHub {
    owner = "ErodeesFleurs";
    repo = "Asterbound";
    inherit rev;
    hash = "sha256-JI5JTYpM/10STqh9dQU8ElwuRlYAJmKOdB8DfqgL1+8=";
  };
  # Upstream nix/compiler.nix takes xclang 23.1.7.1 from the clice overlay;
  # callers of this package may not have that overlay, so fetch its release.
  xclang = pkgs.stdenvNoCC.mkDerivation {
    pname = "xclang";
    version = "23.1.7.1";
    src = fetchurl {
      url =
        {
          x86_64-linux = "https://github.com/clice-io/xclang/releases/download/23.1.7.1/xclang-23.1.7.1-x86_64-unknown-linux-musl.tar.xz";
          aarch64-linux = "https://github.com/clice-io/xclang/releases/download/23.1.7.1/xclang-23.1.7.1-aarch64-unknown-linux-musl.tar.xz";
        }
        .${pkgs.stdenvNoCC.hostPlatform.system};
      hash =
        {
          x86_64-linux = "sha256-3PciVp/Oq0bVCpXtw8aJMg0kup9Rnui+EXwQ1Mv0vs8=";
          aarch64-linux = "sha256-0TR6TCLXeDydIN4mOitkMHirW4wu22CkB+5vXEPvvO8=";
        }
        .${pkgs.stdenvNoCC.hostPlatform.system};
    };
    sourceRoot = "xclang";
    dontConfigure = true;
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -a . "$out/"
      runHook postInstall
    '';
  };
  dependencies = import "${src}/nix/dependencies.nix" {
    pkgs = pkgs.extend (_: _: { inherit xclang; });
  };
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
# Replacing upstream's whole CMakeLists breaks its C++26/runtime contract.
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
