#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu [prefetch replace-once]

const package_file = path self default.nix

def main [updates: string] {
    let rows = $updates | from json
    if ($rows | length) != 1 or $rows.0.status != 'update' {
        error make {msg: 'Release updater requires one numeric version update'}
    }
    let row = $rows.0
    let v = $row.latest
    let original = (open --raw $package_file)
    let hashes = $original | parse --regex '"(?P<hash>sha256-[A-Za-z0-9+/=]+)"' | get hash

    let specs = [
        {
            url: $"https://github.com/Innei/artideck/releases/download/v($v)/adeck-daemon-linux-x64"
            unpack: false
        }
        {
            url: $"https://github.com/Innei/artideck/releases/download/v($v)/adeck-hook-linux-x64"
            unpack: false
        }
        {
            url: $"https://github.com/Innei/artideck/releases/download/v($v)/adeck-daemon-linux-arm64"
            unpack: false
        }
        {
            url: $"https://github.com/Innei/artideck/releases/download/v($v)/adeck-hook-linux-arm64"
            unpack: false
        }
        {
            url: $"https://github.com/Innei/artideck/releases/download/v($v)/adeck-daemon-darwin-arm64"
            unpack: false
        }
        {
            url: $"https://github.com/Innei/artideck/releases/download/v($v)/adeck-hook-darwin-arm64"
            unpack: false
        }
        {
            url: $"https://registry.npmjs.org/artideck/-/artideck-($v).tgz"
            unpack: false
        }
        {
            url: $"https://github.com/Innei/artideck/archive/refs/tags/v($v).tar.gz"
            unpack: true
        }
    ]

    if ($hashes | length) != ($specs | length) {
        error make {
            msg: $"Source layout changed: ($hashes | length) hashes but ($specs | length) URLs"
        }
    }

    mut updated = (
        replace-once
            $original
            $'version = "($row.current)";'
            $'version = "($row.latest)";'
    )
    for item in ($specs | enumerate) {
        let hash = if $item.item.unpack {
            prefetch $item.item.url --unpack
        } else {
            prefetch $item.item.url
        }
        $updated = (replace-once $updated ($hashes | get $item.index) $hash)
    }
    {path: $package_file, original: $original, updated: $updated} | to json
}
