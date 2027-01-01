#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu release-plan
const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    let v = $rows.0.latest
    release-plan $package_file $rows [
        $"https://github.com/concord-net/FlClash/releases/download/v($v)/FlClash-($v)-macos-arm64.dmg"
        $"https://github.com/concord-net/FlClash/releases/download/v($v)/FlClash-($v)-macos-amd64.dmg"
        $"https://github.com/concord-net/FlClash/releases/download/v($v)/FlClash-($v)-linux-amd64.deb"
        $"https://github.com/concord-net/FlClash/releases/download/v($v)/FlClash-($v)-linux-arm64.deb"
    ] | to json
}
