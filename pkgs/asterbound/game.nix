{ pkgs, fetchFromGitHub }:

let
  rev = "b7ee07309d2a5fed6e89268c80b81079cf6c8f32";
  src = fetchFromGitHub {
    owner = "ErodeesFleurs";
    repo = "Asterbound";
    inherit rev;
    hash = "sha256-loTMpL0vphYbJWsMwiG4cQt11M0sFVpuVpfiWeMSMBY=";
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
  cmakeNativeStd = pkgs.lib.versionAtLeast pkgs.cmake.version "4.5";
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
'target_compile_definitions(renderer_regression_tests PRIVATE
    "STAR_BUNDLED_FONTS=\"''${PROJECT_SOURCE_DIR}/../assets/asterbound\"")' \
'target_compile_definitions(renderer_regression_tests PRIVATE
    "STAR_BUNDLED_FONTS=\"${builtins.placeholder "out"}/share/asterbound/assets/asterbound\"")'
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
      builtins.removeAttrs old.meta [ "mainProgram" ]
      // {
        homepage = "https://github.com/ErodeesFleurs/Asterbound";
      }
      // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
        # The GUI package now includes proprietary vendor runtimes.
        license = pkgs.lib.licenses.unfree;
      };
  })
