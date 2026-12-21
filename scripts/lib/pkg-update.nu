# Package updaters prepare complete file contents; the entry point commits them.

const mirrors_file = path self ../../lib/github-mirrors.json

def normalize-mirror [prefix: string] {
    $"($prefix | str trim | str trim --right --char '/')/"
}

export def github-mirrors [] {
    let override = $env.GITHUB_MIRRORS?
    let raw = if $override != null {
        $override
        | split row ','
        | each {|entry| $entry | str trim }
        | where {|entry| $entry != '' }
    } else {
        open $mirrors_file
    }
    $raw | each {|prefix| normalize-mirror $prefix }
}

export def github-mirror-urls [url: string] {
    let is_github = (
        ($url | str starts-with 'https://github.com/')
        or ($url | str starts-with 'https://raw.githubusercontent.com/')
    )
    if $is_github {
        github-mirrors | each {|prefix| $"($prefix)($url)" } | append $url
    } else {
        [$url]
    }
}

export def replace-once [text: string, old: string, new: string] {
    if (($text | split row $old | length) - 1) != 1 {
        error make {msg: $"Expected exactly one occurrence of: ($old)"}
    }
    $text | str replace $old $new
}

export def prefetch-file [url: string, --unpack] {
    let flags = if $unpack { ['--unpack'] } else { [] }
    mut errors = []
    for candidate in (github-mirror-urls $url) {
        let fetched = (
            ^nix store prefetch-file --json --hash-type sha256 --option connect-timeout 15 ...$flags $candidate
            | complete
        )
        if $fetched.exit_code == 0 {
            return ($fetched.stdout | from json)
        }
        $errors = ($errors | append $"($candidate): ($fetched.stderr | str trim)")
    }
    error make {msg: $"Prefetch failed for ($url):\n($errors | str join (char newline))"}
}

export def prefetch [url: string, --unpack] {
    (if $unpack { prefetch-file $url --unpack } else { prefetch-file $url }).hash
}

export def release-plan [
    file: path
    updates: list<any>
    urls: list<string>
    --unpack
] {
    if ($updates | length) != 1 or $updates.0.status != 'update' {
        error make {msg: 'Release updater requires one numeric version update'}
    }
    let row = $updates.0
    let original = (open --raw $file)
    let hashes = $original | parse --regex '"(?P<hash>sha256-[A-Za-z0-9+/=]+)"' | get hash
    if ($hashes | length) != ($urls | length) {
        error make {
            msg: $"Source layout changed: ($hashes | length) hashes but ($urls | length) URLs"
        }
    }
    mut updated = (
        (replace-once
            $original
            $'version = "($row.current)";'
            $'version = "($row.latest)";'
        )
    )
    for asset in ($urls | enumerate) {
        let hash = if $unpack { prefetch $asset.item --unpack } else { prefetch $asset.item }
        $updated = (replace-once $updated ($hashes | get $asset.index) $hash)
    }
    {path: $file, original: $original, updated: $updated}
}

export def read-github-pins [file: path] {
    let blocks = (
        open --raw $file
        | parse --regex '(?s)(?P<block>fetchFromGitHub\s*\{[^}]+\})'
        | get block
    )
    if ($blocks | is-empty) {
        error make {msg: $"No literal fetchFromGitHub sources in ($file)"}
    }
    $blocks | each {|block|
        let owner = $block | parse --regex 'owner = "(?P<value>[^"]+)";' | get value | first
        let repo = $block | parse --regex 'repo = "(?P<value>[^"]+)";' | get value | first
        let rev = $block | parse --regex 'rev = "(?P<value>[^"]+)";' | get value | first
        let hash = $block | parse --regex 'hash = "(?P<hash>sha256-[^"]+)";' | get hash | first
        {block: $block, source: $"($owner)/($repo)", rev: $rev, hash: $hash}
    }
}

export def pins-plan [file: path, updates: list<any>] {
    let original = (open --raw $file)
    let pins = (read-github-pins $file)
    mut updated = $original
    for row in $updates {
        if $row.status != 'changed' or $row.latest !~ '^[0-9a-f]{40}$' {
            error make {msg: 'Commit updater requires a full commit SHA'}
        }
        let matching = $pins | where source == $row.source
        if ($matching | length) != 1 { error make {msg: $"Ambiguous source: ($row.source)"} }
        let pin = $matching.0
        let hash = (
            prefetch $"https://github.com/($row.source)/archive/($row.latest).tar.gz" --unpack
        )
        let revised = (
            (replace-once
                $pin.block
                $'rev = "($row.current)";'
                $'rev = "($row.latest)";'
            )
            | str replace $pin.hash $hash
        )
        $updated = (replace-once $updated $pin.block $revised)
    }
    {path: $file, original: $original, updated: $updated}
}
