{
  lib,
  python3,
  stdenvNoCC,
}:
let
  pythonEnv = python3.withPackages (ps: [
    ps.pyyaml
    ps.websockets
  ]);
in
stdenvNoCC.mkDerivation {
  pname = "flclash-collector";
  version = "0.1.0";

  src = ./.;

  dontConfigure = true;
  dontBuild = true;

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    ${pythonEnv}/bin/python -m unittest discover -s . -v
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 flclash_collector.py $out/bin/flclash-collector
    substituteInPlace $out/bin/flclash-collector \
      --replace-fail '#!/usr/bin/env python3' '#!${pythonEnv}/bin/python3'
    runHook postInstall
  '';

  meta = {
    description = "Collect FlClash / Mihomo connection telemetry and export via OTLP/HTTP";
    license = lib.licenses.mit;
    mainProgram = "flclash-collector";
    platforms = lib.platforms.unix;
  };
}
