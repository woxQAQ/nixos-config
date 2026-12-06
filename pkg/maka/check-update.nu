#!/usr/bin/env nu
use ../../scripts/lib/pkg-updates.nu [nix-string result]

const package_file = path self default.nix
const package_name = '@maka-agent/cli'
const dist_tag = 'nightly'

def main [] {
    let current = (nix-string $package_file version)
    [
        (result $"($package_name)@($dist_tag)" $current {
            let registry = (
                $env.NPM_CONFIG_REGISTRY?
                | default 'https://registry.npmjs.org'
                | str trim --right --char '/'
            )
            let encoded = $package_name | url encode --all
            let release = (http get --max-time 20sec $"($registry)/($encoded)/($dist_tag)")
            {
                version: $release.version
                url: $"https://www.npmjs.com/package/($package_name)/v/($release.version)"
            }
        })
    ] | to json
}
