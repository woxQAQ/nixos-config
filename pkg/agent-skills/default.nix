{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  python3,
}:
let
  anthropicSkills = fetchFromGitHub {
    owner = "anthropics";
    repo = "skills";
    rev = "c82f95bc9d46711013adb11f692bcd915f559ce0";
    hash = "sha256-nRGOpLtU+chTbXIm5j9nKTLWFhGz4I16NF3f0GAZibU=";
  };

  astGrep = fetchFromGitHub {
    owner = "ast-grep";
    repo = "agent-skill";
    rev = "0613dc7f82bbfb3b557380b54726b92f73358460";
    hash = "sha256-HFZVX/UYsct8EMtkczBGJNr9RjjDz77zY6SHS1WlKkc=";
  };

  iHaveAdhd = fetchFromGitHub {
    owner = "ayghri";
    repo = "i-have-adhd";
    rev = "e32d02007cdb317887b52327ea66da0cc9c7a319";
    hash = "sha256-khU2HZcuh6zT1n8dUPbbLC1RtB+Yajmngq3/eOd0Cn4=";
  };

  improve = fetchFromGitHub {
    owner = "shadcn";
    repo = "improve";
    rev = "cac56e1ebd3c279aa9153616cfeac7b174ab90f9";
    hash = "sha256-czQV2LzhVddiT6kz0Wf3z+hHqGBgl4Zh/qw6hN3qEQw=";
  };

  jscpd = fetchFromGitHub {
    owner = "kucherenko";
    repo = "jscpd";
    rev = "69314f454b2e129ca36a0bfc99e8605bbc2dc93b";
    hash = "sha256-j643Jhnwz+9rryQTq+Rf/3yFECvJg2hzrNiU6mbV88o=";
  };

  killAiSlop = fetchFromGitHub {
    owner = "yetone";
    repo = "kill-ai-slop";
    rev = "f6e2ae32b30443ec7bd0da4da971ee18d8f8ffcb";
    hash = "sha256-5kUlXiBbbpwj6UT2VhFIW7f9EFo3iWT0UKWl41PGbQA=";
  };

  mattPocockSkills = fetchFromGitHub {
    owner = "mattpocock";
    repo = "skills";
    rev = "1fffdf0c54d934d4cde43044cdf7477ec5284dfd";
    hash = "sha256-vgoOSkP9+dSqy/O9tmJw2JdtFRptEvM0/tXEK9A6J68=";
  };

  pstack = fetchFromGitHub {
    owner = "backnotprop";
    repo = "pstack";
    rev = "16c0dd4f8ba0b3a56e73216298948df6950f2d55";
    hash = "sha256-5uRbkX4qJ+I1gruUCcsTYpYST9O64/nj+ZO2m85Vn+A=";
  };

  sorryccSkills = fetchFromGitHub {
    owner = "sorrycc";
    repo = "skills";
    rev = "de5ab15197014935539a1a4229f5add2625315eb";
    hash = "sha256-vGtLBS1IlGA8tLpQLoqbztHMZuzWmWwXFPDGWMbv0d0=";
  };

  stopSlop = fetchFromGitHub {
    owner = "hardikpandya";
    repo = "stop-slop";
    rev = "8da1f030185bdfe8471220585162991eaeb970e9";
    hash = "sha256-JMqlCRVEAfwG1TLMDpnamznkBfkmX6e2XyETTTH/TSE=";
  };

  tempadDev = fetchFromGitHub {
    owner = "ecomfe";
    repo = "tempad-dev";
    rev = "e2970eb7a340f4689f0f3c81faa42116c94dce92";
    hash = "sha256-hZh8Xm0bOIYvMu+1PJDpcZYTbUvqTotW7/LMrlMO81c=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "agent-skills";
  version = "0-unstable-2026-10-25";

  dontUnpack = true;

  nativeBuildInputs = [ (python3.withPackages (ps: [ ps.pyyaml ])) ];

  installPhase = ''
    runHook preInstall

    python ${./install-skills.py} "$out/share/skills/agent-skills" \
      anthropic=${anthropicSkills}/skills \
      ast-grep=${astGrep}/ast-grep/skills \
      i-have-adhd=${iHaveAdhd}/skills \
      improve=${improve}/skills \
      jscpd=${jscpd}/skills \
      kill-ai-slop=${killAiSlop}/skill \
      mattpocock=${mattPocockSkills}/skills \
      pstack=${pstack}/skills \
      sorrycc=${sorryccSkills}/skills \
      stop-slop=${stopSlop} \
      tempad-dev=${tempadDev}/agent-plugin/targets/standard/skills

    runHook postInstall
  '';

  meta = {
    description = "Agent skills for code analysis, design, writing, research, learning, and session management";
    license = with lib.licenses; [
      asl20
      mit
    ];
    platforms = lib.platforms.all;
  };
}
