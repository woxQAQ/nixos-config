#!/usr/bin/env nu

# Obelisk's version and skill are maintained by the obelisk flake input.
def main [] {
    [
        {
            source: 'flake/obelisk'
            current: ''
            latest: ''
            status: 'skipped'
            url: ''
            error: ''
        }
    ] | to json
}
