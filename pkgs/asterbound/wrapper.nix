{
  lib,
  callPackage,
  stdenvNoCC,
  bash,
  coreutils,
  jq,
  writeText,
  makeDesktopItem,
  python3,
  replaceVarsWith,
  runCommand,
  mesa,
  xorg-server,
  vulkan-validation-layers,
  starboundAssetsPath ? null,
  storageDir ? null,
  logDir ? null,
  modDir ? null,
  extraAssetDirs ? [ ],
  installDesktopFile ? true,
  installIcon ? true,
}:

let
  game = callPackage ./game.nix { };
  # Upstream ships the migration command separately from the engine.
  importer = replaceVarsWith {
    name = "asterbound-import-openstarbound";
    src = "${game.src}/nix/import-openstarbound.py";
    replacements.python = "${python3}/bin/python3";
    dir = "bin";
    isExecutable = true;
  };
  defaults = writeText "asterbound-paths.json" (builtins.toJSON {
    inherit starboundAssetsPath storageDir logDir modDir extraAssetDirs;
  });
  desktop = makeDesktopItem {
    name = "asterbound";
    desktopName = "Asterbound";
    exec = "asterbound";
    icon = "asterbound";
    categories = [ "Game" ];
    keywords = [ "starbound" "game" "multiplayer" ];
  };
in
stdenvNoCC.mkDerivation {
  pname = "asterbound";
  inherit (game) version;
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  strictDeps = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin" "$out/share"
    # Share binaries/assets instead of copying the heavy build into every override.
    ln -s ${game}/bin/* ${importer}/bin/* "$out/bin/"
    ln -s ${game}/share/asterbound "$out/share/asterbound"
    ln -s ${game}/share/doc "$out/share/doc"
    for binary in asterbound asterbound_server; do
      install -m755 ${./launcher.sh} "$out/bin/$binary"
      substituteInPlace "$out/bin/$binary" \
        --replace-fail '@bash@' '${bash}/bin/bash' \
        --replace-fail '@runtimePath@' '${lib.makeBinPath [ coreutils jq ]}' \
        --replace-fail '@defaults@' '${defaults}' \
        --replace-fail '@game@' '${game}'
    done
    ${lib.optionalString installDesktopFile ''
      ln -s ${desktop}/share/applications "$out/share/applications"
    ''}
    ${lib.optionalString installIcon ''
      # Install the ICO's native icon sizes instead of downscaling
      # the application PNG.
      ${python3.withPackages (p: [ p.pillow ])}/bin/python3 - \
        ${game.src}/source/client/asterbound.ico "$out/share/icons/hicolor" <<'PY'
      from pathlib import Path
      import sys
      from PIL import Image

      with Image.open(sys.argv[1]) as icon:
          for width, height in sorted(icon.ico.sizes()):
              directory = Path(sys.argv[2]) / f"{width}x{height}" / "apps"
              directory.mkdir(parents=True, exist_ok=True)
              icon.ico.getimage((width, height)).save(directory / "asterbound.png")
      PY
    ''}
    runHook postInstall
  '';

  passthru = {
    heavy = game;
    tests.launcher = runCommand "asterbound-launcher-tests" {
      nativeBuildInputs = [ python3 ];
    } ''
      python ${./test-launcher.py} ${./launcher.sh} \
        ${bash}/bin/bash ${lib.makeBinPath [ coreutils jq ]}
      touch "$out"
    '';
    tests.driver-initialization = runCommand "asterbound-driver-initialization" {
      nativeBuildInputs = [ python3 xorg-server ];
    } ''
      export ASTERBOUND_MESA_LIB=${lib.getLib mesa}/lib
      export ASTERBOUND_TEST_VK_LAYER_PATH=${vulkan-validation-layers}/share/vulkan/explicit_layer.d
      # Exercise the real engine and Mesa/LLVM with synchronization validation,
      # on an authenticated private Xvfb with GLX disabled and no commercial assets.
      python ${game.src}/scripts/ci/linux/with-test-display.py \
        ${game}/libexec/renderer_regression_tests --gtest_output=xml:results.xml \
        > "$out" 2>&1 || { cat "$out"; exit 1; }
      python - <<'PY'
      import xml.etree.ElementTree as ET
      result = ET.parse("results.xml").getroot()
      assert int(result.attrib["tests"]) > 0, "No Vulkan tests ran"
      assert not result.findall(".//skipped"), "Vulkan tests were skipped"
      assert int(result.attrib["failures"]) == 0, "Vulkan pixel/validation failures"
      assert int(result.attrib["errors"]) == 0, "Vulkan test errors"
      PY
    '';
  };
  meta = game.meta // {
    description = "Asterbound client, server and tools with configurable runtime paths";
    mainProgram = "asterbound";
  };
}
