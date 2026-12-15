#!/usr/bin/env nu
use ../../scripts/lib/pkg-update.nu [prefetch-file pins-plan read-github-pins replace-once]

const package_file = path self default.nix
const subprojects_file = path self subprojects.nix

# Parse a Meson [wrap-git] file pointing at a GitHub repository pinned by SHA.
def parse-wrap [file: path] {
    let content = (open --raw $file)
    if $content !~ '(?m)^\[wrap-git\]\s*$' {
        error make {msg: $"Expected a [wrap-git] section in ($file)"}
    }
    let urls = (
        $content
        | parse --regex '(?m)^\s*url\s*=\s*(?P<value>\S+)\s*$'
        | get value
    )
    let revisions = (
        $content
        | parse --regex '(?m)^\s*revision\s*=\s*(?P<value>\S+)\s*$'
        | get value
    )
    if ($urls | length) != 1 or ($revisions | length) != 1 {
        error make {msg: $"Unexpected wrap format in ($file)"}
    }
    let repo = (
        $urls.0
        | parse --regex '^https://github\.com/(?P<owner>[^/]+)/(?P<repo>[^/]+?)(?:\.git)?$'
    )
    if ($repo | length) != 1 {
        error make {msg: $"Unsupported wrap URL in ($file): ($urls.0)"}
    }
    let rev = $revisions.0
    if $rev !~ '^[0-9a-f]{40}$' {
        error make {msg: $"Expected a 40-char commit SHA in ($file), got: ($rev)"}
    }
    {
        source: $"($repo.0.owner)/($repo.0.repo)"
        rev: $rev
    }
}

def main [updates: string] {
    let rows = $updates | from json
    if ($rows | length) != 1 or $rows.0.status != 'update' {
        error make {msg: 'Release updater requires one numeric version update'}
    }
    let row = $rows.0
    let v = $row.latest
    let release = (
        prefetch-file
        $"https://github.com/waydroid-helper/waydroid-helper/archive/refs/tags/v($v).tar.gz"
        --unpack
    )

    let original = (open --raw $package_file)
    let hashes = $original | parse --regex '"(?P<hash>sha256-[A-Za-z0-9+/=]+)"' | get hash
    if ($hashes | length) != 1 {
        error make {
            msg: $"Source layout changed: ($hashes | length) hashes in ($package_file), expected 1"
        }
    }
    mut updated = (
        replace-once
            $original
            $'version = "($row.current)";'
            $'version = "($v)";'
    )
    $updated = (replace-once $updated $hashes.0 $release.hash)
    let package_plan = {path: $package_file, original: $original, updated: $updated}

    let wrap_dir = $release.storePath | path join subprojects
    if not ($wrap_dir | path exists) {
        error make {msg: $"Missing subprojects directory in v($v)"}
    }
    let wraps = (
        ls $wrap_dir
        | where name =~ '\.wrap$'
        | sort-by name
        | each {|entry| parse-wrap $entry.name }
    )
    let current_pins = (read-github-pins $subprojects_file)
    let wrap_sources = $wraps | get source | sort
    let pin_sources = $current_pins | get source | sort
    if $wrap_sources != $pin_sources {
        error make {
            msg: $"Subproject layout changed: wraps ($wrap_sources | str join ', ') vs subprojects.nix ($pin_sources | str join ', ')"
        }
    }
    let subproject_updates = (
        $current_pins
        | each {|pin|
            let target = $wraps | where source == $pin.source | first
            if $target.rev != $pin.rev {
                {
                    source: $pin.source
                    current: $pin.rev
                    latest: $target.rev
                    status: 'changed'
                }
            }
        }
        | compact
    )
    let subprojects_plan = (pins-plan $subprojects_file $subproject_updates)
    let files = if $subprojects_plan.updated == $subprojects_plan.original {
        [$package_plan]
    } else {
        [$package_plan $subprojects_plan]
    }
    {files: $files} | to json
}
