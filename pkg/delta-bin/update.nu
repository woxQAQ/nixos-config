#!/usr/bin/env nu
use ../../scripts/lib/pkg-updates.nu github-json
use ../../scripts/lib/pkg-update.nu release-plan

const package_file = path self default.nix
const repo = 'zed-industries/delta-nix'
const index = 'releases.json'
# Archive order must match the hash order in default.nix.
const systems = ['x86_64-linux' 'aarch64-linux']

# Release archives name the architecture the way hostPlatform reports it.
def archive-url [version: string, system: string] {
    let arch = $system | str replace --regex '-linux$' ''
    $"https://releases.delta.dev/releases/stable/($version)/delta-linux-($arch).tar.gz"
}

def main [updates: string] {
    let rows = $updates | from json
    let version = $rows.0.latest
    let release = github-json $repo $index | get $version
    let urls = ($systems | each {|system|
        let published = ($release | get $system).url
        # default.nix builds archive URLs from the version alone, so a moved
        # repository index leaves that pin unbuildable until it is updated.
        let expected = (archive-url $version $system)
        if $published != $expected {
            error make {
                msg: $"Archive URL for ($system) changed to ($published); update default.nix"
            }
        }
        $published
    })
    release-plan $package_file $rows $urls | to json
}
