#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu release-plan

const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    let version = $rows.0.latest
    let registry = (
        $env.NPM_CONFIG_REGISTRY?
        | default 'https://registry.npmjs.org'
        | str trim --right --char '/'
    )
    release-plan $package_file $rows [$"($registry)/material-icon-theme/-/material-icon-theme-($version).tgz"] | to json
}
