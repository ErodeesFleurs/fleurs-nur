{ pkgs, fetchFromGitHub }:

let
  rev = "eed304d7bf0a9a73d4e719bd4a59d1b1978c72e8";
  src = fetchFromGitHub {
    owner = "ErodeesFleurs";
    repo = "Asterbound";
    inherit rev;
    hash = "sha256-eoJoaw33z2GocGY9iTjj3lpZyWIiSMdijLXQXAbO6l0=";
  };
  dependencies = import "${src}/nix/dependencies.nix" { inherit pkgs; };
  cmakeNativeStd = pkgs.lib.versionAtLeast pkgs.cmake.version "4.5";
in
assert pkgs.lib.assertMsg (
  pkgs.lib.versionAtLeast dependencies.libcpr.version "1.14.2"
) "Asterbound requires CPR 1.14.2 or newer.";
# Keep the compiler, static C++ dependencies, Lua patches and checks together.
# Replacing upstream's whole CMakeLists breaks its C++23/runtime contract.
(pkgs.callPackage "${src}/nix/asterbound.nix" {
  inherit src dependencies;
  stdenv = dependencies.stdenv;
  sourceIdentifier = builtins.substring 0 7 rev;
  steamSupport = pkgs.stdenv.hostPlatform.isx86_64;
}).overrideAttrs
  (old: {
    # CPR's SamePatchVersion policy rejects newer releases. Preserve the
    # minimum above, but request the actual matching headers/library version.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace source/CMakeLists.txt \
        --replace-fail 'find_package(cpr 1.14.2 CONFIG REQUIRED)' \
        'find_package(cpr ${dependencies.libcpr.version} CONFIG REQUIRED)'
    '' + pkgs.lib.optionalString cmakeNativeStd ''
      substituteInPlace cmake/StarStd.cmake \
        --replace-fail 'add_library(star_std STATIC)
target_sources(star_std PUBLIC FILE_SET CXX_MODULES
  BASE_DIRS "''${std_module_directory}" FILES "''${std_module_source}")
# std is a standard-library module, not a project-defined reserved name.
target_compile_options(star_std PRIVATE -Wno-reserved-module-identifier)
target_link_libraries(star_std PRIVATE star_build_config)
# Clang requires standard-library BMIs and their importers to agree on these
# language features, including importers that do not link star_build_config.
target_compile_options(star_std PUBLIC "$<$<COMPILE_LANGUAGE:CXX>:-fno-rtti;-fno-exceptions>")
set_target_properties(star_std PROPERTIES CXX_SCAN_FOR_MODULES ON)' \
        'add_library(star_std INTERFACE)
target_compile_options(star_std INTERFACE "$<$<COMPILE_LANGUAGE:CXX>:-fno-rtti;-fno-exceptions>")'
    '';
    # CMake 4.5 discovers import std itself; use the same xclang manifest,
    # with only one BMI provider and the project's existing glibc header shims.
    cmakeFlags = (old.cmakeFlags or [ ]) ++ pkgs.lib.optionals cmakeNativeStd [
      (pkgs.lib.cmakeFeature "CMAKE_CXX_STDLIB_MODULES_JSON"
        "${dependencies.stdenv.cc.bundledRuntime}/${dependencies.stdenv.hostPlatform.config}/usr/lib/libc++.modules.json")
    ];
    preConfigure = (old.preConfigure or "") + pkgs.lib.optionalString cmakeNativeStd ''
      export CXXFLAGS="''${CXXFLAGS-} -isystem ${src}/cmake/standard_headers"
    '';
    # Upstream exports every executable symbol. Its static mimalloc new operators
    # then interpose on Mesa/LLVM's libstdc++ without matching scalar deletes,
    # causing an invalid free during GL driver initialization.
    env = (old.env or { }) // {
      NIX_LDFLAGS = (old.env.NIX_LDFLAGS or "") + " --exclude-libs=ALL";
    };
    # Only the final package installs game launchers. Do not leave the upstream
    # JSON-interpolating/shared-config scripts reachable through passthru.heavy.
    postInstall = (old.postInstall or "") + ''
      rm "$out/bin/asterbound" "$out/bin/asterbound_server"
    '';
    meta =
      builtins.removeAttrs old.meta [ "mainProgram" ]
      // {
        homepage = "https://github.com/ErodeesFleurs/Asterbound";
      }
      // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
        # The GUI package now includes proprietary vendor runtimes.
        license = pkgs.lib.licenses.unfree;
      };
  })
