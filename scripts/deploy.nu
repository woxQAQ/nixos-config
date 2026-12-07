#!/usr/bin/env nu

# Build a NixOS host closure locally, copy it to the target over SSH, and
# activate it inside an interactive TTY (so sudo and passphrase-protected
# agenix identities can prompt normally).

const repo_root = path self ..

const known_targets = {
    selfcloud: 'woxQAQ@192.168.31.117'
}

const valid_actions = [switch boot test dry-activate]
const bootstrap_dropin_dir = '/run/systemd/system/nix-daemon.service.d'
const bootstrap_dropin_file = '/run/systemd/system/nix-daemon.service.d/99-deploy-bootstrap.conf'

def resolve-target [host: string, override: string]: nothing -> string {
    if not ($override | is-empty) {
        return $override
    }
    let default_target = $known_targets | get --optional $host
    if ($default_target | is-empty) {
        let known = $known_targets | columns | str join ', '
        error make {
            msg: $"No default SSH target for host '($host)'. Pass --target user@host (known hosts: ($known))."
        }
    }
    $default_target
}

def build-bootstrap-enable-cmd [use_sudo: bool]: nothing -> string {
    let prefix = if $use_sudo { 'sudo ' } else { '' }
    $"($prefix)sh -c 'mkdir -p ($bootstrap_dropin_dir) && printf \"[Service]\\nEnvironment=\\042NIX_CONFIG=extra-trusted-users = @wheel\\042\\n\" > ($bootstrap_dropin_file) && systemctl daemon-reload && systemctl restart nix-daemon.service'"
}

def build-bootstrap-cleanup-cmd [use_sudo: bool]: nothing -> string {
    let prefix = if $use_sudo { 'sudo ' } else { '' }
    $"($prefix)sh -c '\(rm -f ($bootstrap_dropin_file) && rmdir ($bootstrap_dropin_dir) 2>/dev/null || true\) && systemctl daemon-reload && systemctl restart nix-daemon.service'"
}

def build-remote-cmd [
    toplevel: string
    action: string
    use_sudo: bool
    cleanup_bootstrap: bool
]: nothing -> string {
    let prefix = if $use_sudo { 'sudo ' } else { '' }
    let activate = $"($prefix)env NIXOS_REBUILD_NO_SYSTEMD_RUN=1 ($toplevel)/bin/switch-to-configuration ($action)"
    let switch_cmd = if $action in [switch boot] {
        $"($prefix)nix-env -p /nix/var/nix/profiles/system --set ($toplevel) && ($activate)"
    } else {
        $activate
    }
    if $cleanup_bootstrap {
        $"(build-bootstrap-cleanup-cmd $use_sudo) && ($switch_cmd)"
    } else {
        $switch_cmd
    }
}

def ssh-tty-args [ssh_target: string, port: int, remote_cmd: string]: nothing -> list<string> {
    [-t]
    | append (if $port != 22 {
        [
            -p
            ($port | into string)
        ]
    } else {
        []
    })
    | append [$ssh_target $remote_cmd]
}

# Build locally and deploy a NixOS configuration to a remote host over SSH.
def main [
    host: string = 'selfcloud' # NixOS host name in nixosConfigurations.
    --target (-t): string = '' # SSH target (e.g. woxQAQ@192.168.31.117).
    --action (-a): string = 'switch' # Activation action: switch, boot, test, or dry-activate.
    --port (-p): int = 22 # SSH port.
    --bootstrap # Temporarily grant @wheel trusted-users on remote nix-daemon via sudo for first-time deploy.
    --no-sudo # Run activation without sudo (automatic when target starts with root@).
    --build-only # Build locally and print the store path without copying or activating.
    --dry-run # Print the commands that would run without executing them.
    --show-trace # Pass --show-trace to nix build.
] {
    if $action not-in $valid_actions {
        error make {
            msg: $"Invalid --action '($action)'. Expected one of: ($valid_actions | str join ', ')"
        }
    }
    if $port < 1 or $port > 65535 {
        error make {msg: $"Invalid --port ($port)"}
    }

    let ssh_target = resolve-target $host $target
    let use_sudo = (not $no_sudo) and (not ($ssh_target | str starts-with 'root@'))
    let flake_attr = $"($repo_root)#nixosConfigurations.($host).config.system.build.toplevel"

    let build_args = (
        [build --no-link --no-update-lock-file --print-out-paths]
        | append (if $show_trace { [--show-trace] } else { [] })
        | append [$flake_attr]
    )

    if $dry_run {
        print $"[dry-run] nix ($build_args | str join ' ')"
        if not $build_only {
            let port_flag = if $port != 22 { $"-p ($port) " } else { '' }
            if $bootstrap {
                let enable_cmd = build-bootstrap-enable-cmd $use_sudo
                print $"[dry-run] ssh -t ($port_flag)($ssh_target) ($enable_cmd | to json)"
            }
            let ssh_opts = if $port != 22 { $"NIX_SSHOPTS='-p ($port)' " } else { '' }
            print $"[dry-run] ($ssh_opts)nix copy --no-check-sigs --to ssh-ng://($ssh_target) <toplevel>"
            let remote_cmd = (build-remote-cmd
                '<toplevel>'
                $action
                $use_sudo
                $bootstrap
            )
            print $"[dry-run] ssh -t ($port_flag)($ssh_target) ($remote_cmd | to json)"
        }
        return
    }

    print $"(ansi cyan)==> Building ($host) locally...(ansi reset)"
    let toplevel = (^nix ...$build_args | str trim)
    if ($toplevel | is-empty) or not ($toplevel | str starts-with '/nix/store/') {
        error make {msg: $"Unexpected nix build output: ($toplevel)"}
    }
    print $"(ansi green)==> Built: ($toplevel)(ansi reset)"

    if $build_only {
        return
    }

    if $bootstrap {
        print $"(ansi cyan)==> Bootstrapping temporary @wheel trusted-users on ($ssh_target) via sudo...(ansi reset)"
        let enable_cmd = build-bootstrap-enable-cmd $use_sudo
        ^ssh ...(ssh-tty-args $ssh_target $port $enable_cmd)
    }

    print $"(ansi cyan)==> Copying closure to ($ssh_target)...(ansi reset)"
    let copy_env = if $port != 22 {
        let existing = $env.NIX_SSHOPTS? | default ''
        {
            NIX_SSHOPTS: ($"($existing) -p ($port)" | str trim)
        }
    } else {
        {}
    }
    try {
        with-env $copy_env {
            ^nix copy --no-check-sigs --to $"ssh-ng://($ssh_target)" $toplevel
        }
    } catch {|err|
        if $bootstrap {
            print -e $"(ansi yellow)Note: temporary drop-in ($bootstrap_dropin_file) may still exist on ($ssh_target) until cleaned up or rebooted.(ansi reset)"
        } else {
            print -e $"(ansi yellow)Hint: if nix copy failed due to an untrusted signature, retry once with `--bootstrap` (uses sudo on ($ssh_target) without needing root SSH login).(ansi reset)"
        }
        error make {msg: $err.msg}
    }

    print $"(ansi cyan)==> Activating (($action)) on ($ssh_target) with interactive TTY...(ansi reset)"
    let remote_cmd = build-remote-cmd $toplevel $action $use_sudo $bootstrap
    ^ssh ...(ssh-tty-args $ssh_target $port $remote_cmd)
    print $"(ansi green)==> Deploy ($host) (($action)) complete.(ansi reset)"
}
