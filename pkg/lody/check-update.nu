#!/usr/bin/env nu
use ../../scripts/lib/pkg-updates.nu github-tags

const pins_file = path self pins.json

def main [] {
    let current = (open $pins_file).version
    [
        (github-tags 'LodyAI/Lody' 'lody-electron-v' $current)
    ] | to json
}
