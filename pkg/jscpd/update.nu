#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu release-plan
const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    let v = $rows.0.latest
    release-plan $package_file $rows [
        $"https://github.com/kucherenko/jscpd/releases/download/v($v)/jscpd-linux-x64-musl.tar.gz"
        $"https://github.com/kucherenko/jscpd/releases/download/v($v)/jscpd-linux-arm64-musl.tar.gz"
        $"https://github.com/kucherenko/jscpd/releases/download/v($v)/jscpd-darwin-arm64.tar.gz"
        $"https://github.com/kucherenko/jscpd/releases/download/v($v)/jscpd-darwin-x64.tar.gz"
    ] | to json
}
