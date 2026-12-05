#!/usr/bin/env nu
use ../../scripts/lib/pkg-updates.nu [github-json nix-string result]

const package_file = path self default.nix
const repo = 'zed-industries/delta-nix'
# Delta registers releases in a repository index instead of GitHub releases.
const index = 'releases.json'
# The newest index entry may cover only some systems, while this package pins
# one archive per system.
const systems = ['x86_64-linux' 'aarch64-linux']

def main [] {
    let current = (nix-string $package_file version)
    [
        (result $repo $current {
            let complete = (
                github-json $repo $index
                | transpose version assets
                | where {|release| $systems | all {|system| $system in $release.assets } }
            )
            {
                version: ($complete | get version | sort --natural | last)
                url: $"https://github.com/($repo)/blob/HEAD/($index)"
            }
        })
    ] | to json
}
