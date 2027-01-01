#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu release-plan

const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    let v = $rows.0.latest
    release-plan $package_file $rows [
        $"https://github.com/LodyAI/Lody/releases/download/lody-electron-v($v)/Lody-($v)-x86_64.AppImage"
        $"https://github.com/LodyAI/Lody/releases/download/lody-electron-v($v)/Lody-($v)-arm64.dmg"
    ] | to json
}
