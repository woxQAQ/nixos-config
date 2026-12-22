#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu release-plan

const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    let v = $rows.0.latest
    release-plan $package_file $rows [
        $"https://github.com/nkzw-tech/codiff/releases/download/v($v)/codiff_($v)_amd64.deb"
        $"https://github.com/nkzw-tech/codiff/releases/download/v($v)/Codiff-darwin-arm64-($v).zip"
    ] | to json
}
