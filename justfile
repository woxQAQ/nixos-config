set shell := ["bash", "-euo", "pipefail", "-c"]

export NIXOS_HOST := env_var_or_default("NIXOS_HOST", "woxQAQ")
export DARWIN_HOST := env_var_or_default("DARWIN_HOST", "woxMac")
export WOXVIM_FLAKE_INPUT := env_var_or_default("WOXVIM_FLAKE_INPUT", "woxVim")
export SECRET_FLAKE_INPUT := env_var_or_default("SECRET_FLAKE_INPUT", "secrets")
export TRACE := env_var_or_default("TRACE", "0")
export OPTIONS := env_var_or_default("OPTIONS", "")
[private]
_os := `uname`
[private]
_nix := if _os == "Darwin" { "nix --extra-experimental-features 'nix-command flakes'" } else { "nix" }
[private]
_system := `nix eval --extra-experimental-features 'nix-command flakes' --impure --raw --expr builtins.currentSystem`
[private]
_nixos_hosts := "woxQAQ wsl windows-vm1 selfcloud"
[private]
_darwin_hosts := "woxMac woxMac-m1"

# Rebuild and switch the host saved by select-host.
[group('system')]
rebuild:
    #!/usr/bin/env bash
    set -euo pipefail

    if [[ ! -s host ]]; then
      just select-host
    fi

    selected_host=$(cat host)
    for candidate in {{ _nixos_hosts }}; do
      if [[ "$selected_host" == "$candidate" ]]; then
        exec env NIXOS_HOST="$selected_host" just switch
      fi
    done
    for candidate in {{ _darwin_hosts }}; do
      if [[ "$selected_host" == "$candidate" ]]; then
        exec env DARWIN_HOST="$selected_host" just switch-darwin
      fi
    done

    echo "Unknown host '$selected_host'. Run 'just select-host' again." >&2
    exit 1

# Select a host interactively, or save the supplied host name.
[group('system')]
select-host selected="":
    #!/usr/bin/env bash
    set -euo pipefail

    hosts=({{ _nixos_hosts }} {{ _darwin_hosts }})
    selected_host={{ quote(selected) }}
    if [[ -z "$selected_host" ]]; then
      PS3="Select host: "
      select selected_host in "${hosts[@]}"; do
        if [[ -n "$selected_host" ]]; then
          break
        fi
        echo "Choose a number from the list." >&2
      done
    fi

    for candidate in "${hosts[@]}"; do
      if [[ "$selected_host" == "$candidate" ]]; then
        printf '%s\n' "$selected_host" > host
        echo "Selected host: $selected_host"
        exit 0
      fi
    done

    echo "No valid host selected; host file unchanged." >&2
    exit 1

# List available recipes grouped by category.
[group('help')]
list:
    @just --list

alias l := list

# Format and automatically fix supported files.
[group('quality')]
fmt:
    {{ _nix }} fmt
    oxfmt

# Run the same hooks as prek in a Nix build, without changing the working tree.
[group('quality')]
check:
    {{ _nix }} build --no-link --no-update-lock-file ".#checks.{{ _system }}.pre-commit"

# Evaluate each suite separately to bound memory across host variants.
[group('quality')]
check-tests:
    #!/usr/bin/env bash
    set -euo pipefail
    for suite in tests/*.nix; do
      echo "Checking $suite"
      NIX_TEST_SUITE="$suite" {{ _nix }} eval --impure --no-update-lock-file --json --expr '
        let
          flake = builtins.getFlake (toString ./.);
          suite = ./. + ("/" + builtins.getEnv "NIX_TEST_SUITE");
          result = import suite { inherit flake; };
          passed = x: if builtins.isAttrs x then builtins.all passed (builtins.attrValues x) else x == true;
        in assert passed result; result
      '
    done

# Evaluate host configurations and their integration tests without switching.
[group('quality')]
check-hosts: check-tests
    # Force derivations in --apply so attribute lookup does not hide evaluation errors.
    {{ _nix }} eval --no-update-lock-file --json .#nixosConfigurations --apply 'builtins.mapAttrs (_: host: host.config.system.build.toplevel.drvPath)'
    {{ _nix }} eval --no-update-lock-file --json .#darwinConfigurations --apply 'builtins.mapAttrs (_: host: host.config.system.build.toplevel.drvPath)'

# Start the Nix REPL.
[group('development')]
repl:
    {{ _nix }} repl

# Enter the default development shell.
[group('development')]
shell:
    {{ _nix }} develop

# Update selected root inputs (or all inputs) and sync the dev lock's root snapshot.
[group('updates')]
[positional-arguments]
bump-flake *inputs:
    {{ _nix }} flake update --flake . "$@"
    {{ _nix }} flake update --flake ./outputs/dev root

# Upgrade development tools and sync the root snapshot.
[group('updates')]
bump-dev:
    {{ _nix }} flake update --flake ./outputs/dev

# Update the secrets flake input.
[group('updates')]
bump-secrets:
    just bump-flake "$SECRET_FLAKE_INPUT"

# Update woxVim and switch the saved host.
[group('updates')]
bump-woxvim:
    #!/usr/bin/env bash
    set -euo pipefail

    just bump-flake "$WOXVIM_FLAKE_INPUT"

    just rebuild

alias bump-woxVim := bump-woxvim

# Rebuild and switch the selected NixOS host.
[group('system')]
switch: fmt
    #!/usr/bin/env bash
    set -euo pipefail

    flags=()

    if [[ "$TRACE" == "1" ]]; then
      flags+=(--show-trace)
    fi

    if [[ -n "$OPTIONS" ]]; then
      read -r -a extra_options <<< "$OPTIONS"
      flags+=("${extra_options[@]}")
    fi

    nixos-rebuild switch --sudo \
      --flake ".#$NIXOS_HOST" \
      "${flags[@]}"

# Rebuild and switch the WSL host.
[group('system')]
switch-wsl: fmt
    #!/usr/bin/env bash
    set -euo pipefail

    flags=()

    if [[ "$TRACE" == "1" ]]; then
      flags+=(--show-trace)
    fi

    nixos-rebuild switch --sudo --flake ".#wsl" "${flags[@]}"

# Rebuild and switch the selected macOS host.
[group('darwin')]
[group('system')]
switch-darwin: fmt
    #!/usr/bin/env bash
    set -euo pipefail

    flags=()

    if [[ "$TRACE" == "1" ]]; then
      flags+=(--show-trace)
    fi

    sudo darwin-rebuild switch \
      --flake ".#$DARWIN_HOST" \
      "${flags[@]}"

# Check Homebrew, installing it when missing.
[group('darwin')]
check-brew:
    #!/usr/bin/env bash
    set -euo pipefail

    if command -v brew &>/dev/null; then
      echo "Homebrew installed"
    else
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
      exit 1
    fi

# Verify and repair the Nix store.
[group('maintenance')]
check-store:
    sudo nix-store --repair --verify --check-contents

# Delete system and user Nix generations older than seven days.
[group('maintenance')]
clean:
  sudo nix profile wipe-history --profile /nix/var/nix/profiles/system
  # Wipe out home-manager's history
  # nix profile wipe-history --profile $"($env.XDG_STATE_HOME)/nix/profiles/home-manager"
  nix profile wipe-history --profile $XDG_STATE_HOME/nix/profiles/home-manager
[group('maintenance')]
gc:
  # garbage collect all unused nix store entries(system-wide)
  sudo nix-collect-garbage --delete-older-than 7d
  # garbage collect all unused nix store entries(for the user - home-manager)
  # https://github.com/NixOS/nix/issues/8508
  nix-collect-garbage --delete-older-than 7d

# Build and run the headless computer-use VM with a persistent state disk.
[group('cua-vm')]
cua-vm:
    #!/usr/bin/env bash
    set -euo pipefail
    vm_out=$({{ _nix }} build --no-link --no-update-lock-file --print-out-paths .#nixosConfigurations.cua-vm.config.system.build.vm)
    state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/cua-vm"
    mkdir -p "$state_dir"
    export NIX_DISK_IMAGE="$state_dir/cua-vm.qcow2"
    exec "$vm_out/bin/run-cua-vm-vm"

# Build and run the headless computer-use VM with a temporary disk discarded on exit.
[group('cua-vm')]
cua-vm-ephemeral:
    #!/usr/bin/env bash
    set -euo pipefail
    vm_out=$({{ _nix }} build --no-link --no-update-lock-file --print-out-paths .#nixosConfigurations.cua-vm.config.system.build.vm)
    tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/cua-vm.XXXXXX")
    trap 'rm -rf "$tmp_dir"' EXIT
    export NIX_DISK_IMAGE="$tmp_dir/cua-vm.qcow2"
    "$vm_out/bin/run-cua-vm-vm"

# Delete the persistent cua-vm state disk so the next boot starts fresh.
[group('cua-vm')]
cua-vm-reset:
    #!/usr/bin/env bash
    set -euo pipefail
    disk="${XDG_STATE_HOME:-$HOME/.local/state}/cua-vm/cua-vm.qcow2"
    rm -f "$disk"
    echo "Removed $disk"

# Forward cua-vm's loopback x11vnc (:5900) to localhost:5900 over SSH.
[group('cua-vm')]
cua-vm-vnc:
    ssh -N -L 5900:127.0.0.1:5900 \
      -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null \
      -p 2222 woxQAQ@127.0.0.1
