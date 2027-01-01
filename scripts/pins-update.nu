#!/usr/bin/env nu

# Shared checker/planner for packages declared in pkg/<name>/pins.json.
# Both default.nix and this script read pins.json, so URLs and hashes are
# addressed by name rather than matched by source-text order.

use lib/pkg-updates.nu [github result]
use lib/pkg-update.nu prefetch

def expand-url [template: string, version: string] {
    $template | str replace --all '{version}' $version
}

def check [package_dir: path] {
    let pins = open ($package_dir | path join pins.json)
    let upstream = $pins.upstream
    match $upstream.kind {
        'github-release' => [
            (result $upstream.repo $pins.version {
                let release = (github $"repos/($upstream.repo)/releases/latest")
                {
                    version: ($release.tag_name | str replace --regex '^v' '')
                    url: $release.html_url
                }
            })
        ]
        _ => { error make {msg: $"Unsupported upstream kind: ($upstream.kind)"} }
    }
}

def plan [package_dir: path, updates: string] {
    let rows = $updates | from json
    if ($rows | length) != 1 or $rows.0.status != 'update' {
        error make {msg: 'Pins updater requires one numeric version update'}
    }
    let version = $rows.0.latest
    let pins_file = $package_dir | path join pins.json
    let original = (open --raw $pins_file)
    let parsed = $original | from json
    mut new_sources = $parsed.sources
    for name in (($parsed.sources | columns) | sort) {
        let spec = $parsed.sources | get $name
        let url = (expand-url $spec.url $version)
        let unpack = $spec.unpack? | default false
        let hash = (if $unpack { prefetch $url --unpack } else { prefetch $url })
        $new_sources = ($new_sources | upsert $name ($spec | upsert hash $hash))
    }
    let updated_pins = $parsed | upsert version $version | upsert sources $new_sources
    {
        path: $pins_file
        format: 'json'
        original: $original
        updated: (($updated_pins | to json --indent 2) + "\n")
    }
}

def main [mode: string, package_dir: path, updates: string = ''] {
    match $mode {
        'check' => { print ((check $package_dir) | to json) }
        'plan' => { print ((plan $package_dir $updates) | to json) }
        _ => { error make {msg: $"Unknown pins-update mode: ($mode)"} }
    }
}
