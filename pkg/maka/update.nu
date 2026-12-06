#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu [prefetch replace-once]

const package_file = path self default.nix

# Package order matches the platform entries in default.nix.
const packages = [
    'cli-linux-x64-gnu'
    'cli-linux-arm64-gnu'
    'cli-darwin-arm64'
]

def main [updates: string] {
    let rows = $updates | from json
    if ($rows | length) != 1 or $rows.0.status not-in [update changed] {
        error make {msg: 'Maka updater requires one version update'}
    }
    let row = $rows.0
    let registry = (
        $env.NPM_CONFIG_REGISTRY?
        | default 'https://registry.npmjs.org'
        | str trim --right --char '/'
    )
    let original = (open --raw $package_file)
    let blocks = (
        $original
        | parse --regex '(?s)pkg = "(?P<pkg>[^"]+)";\s*hash = "(?P<hash>sha256-[A-Za-z0-9+/=]+)";'
    )
    if ($blocks | length) != ($packages | length) {
        error make {
            msg: $"Expected ($packages | length) platform hashes in ($package_file), found ($blocks | length)"
        }
    }
    mut updated = (
        replace-once
            $original
            $'version = "($row.current)";'
            $'version = "($row.latest)";'
    )
    for block in $blocks {
        let url = $"($registry)/@maka-agent/($block.pkg)/-/($block.pkg)-($row.latest).tgz"
        let hash = (prefetch $url)
        $updated = (replace-once $updated $block.hash $hash)
    }
    {path: $package_file, original: $original, updated: $updated} | to json
}
