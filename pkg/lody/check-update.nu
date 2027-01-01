#!/usr/bin/env nu
use ../../scripts/lib/pkg-updates.nu [github-tags nix-string]

const package_file = path self default.nix

def main [] {
    let current = (nix-string $package_file version)
    [
        (github-tags 'LodyAI/Lody' 'lody-electron-v' $current)
    ] | to json
}
