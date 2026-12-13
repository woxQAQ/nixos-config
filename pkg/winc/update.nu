#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu release-plan

const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    let v = $rows.0.latest
    release-plan $package_file $rows [
        $"https://github.com/DEEIX-AI/Winc/releases/download/v($v)/Winc-($v)-linux-x64.deb"
        $"https://github.com/DEEIX-AI/Winc/releases/download/v($v)/Winc-($v)-linux-arm64.deb"
        $"https://github.com/DEEIX-AI/Winc/releases/download/v($v)/Winc-($v)-macos-arm64.dmg"
        $"https://github.com/DEEIX-AI/Winc/releases/download/v($v)/Winc-($v)-macos-x64.dmg"
    ] | to json
}
