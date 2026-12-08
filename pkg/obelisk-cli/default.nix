{
  obelisk-cli,
}:
# Upstream ships no Grok CLI / Delta IDE providers. Inject ours into the built
# dist tree and register them in the builtin provider registry while keeping
# upstream's build, wrapper, skill, and install checks intact.
obelisk-cli.overrideAttrs (old: {
  postInstall = (old.postInstall or "") + ''
    providersDir="$out/lib/obelisk/dist/core/src/providers"
    cp ${./providers/grok.js} "$providersDir/grok.js"
    cp ${./providers/delta.js} "$providersDir/delta.js"

    substituteInPlace "$providersDir/builtins.js" \
      --replace-fail \
        'import { createProviderRegistry } from "./registry.js";' \
        $'import { createDeltaProvider } from "./delta.js";\nimport { createGrokProvider } from "./grok.js";\nimport { createProviderRegistry } from "./registry.js";' \
      --replace-fail \
        'return createProviderRegistry([' \
        $'return createProviderRegistry([\n        createDeltaProvider({ rootDir: roots[\'delta\'] }),\n        createGrokProvider({ rootDir: roots[\'grok\'] }),'
  '';
})
