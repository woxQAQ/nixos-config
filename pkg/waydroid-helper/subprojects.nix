{ fetchFromGitHub }:
{
  # Meson wrap subprojects; pkg/waydroid-helper/update.nu syncs these pins from
  # each release's subprojects/*.wrap files alongside default.nix.
  casilda = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "casilda";
    rev = "abb43362fc6ffcb24ffd5c0def2bc4a853ab9c33";
    hash = "sha256-biiNKgncLEgF7I3ee3yQkeZbbco7nMTg96BRs6ZZzMA=";
  };

  libmanette = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "libmanette";
    rev = "f04d4ebaac8043dc54570769f441ef421ba7042a";
    hash = "sha256-CO0qwtvckCrRv7ojiA0u9OhABvmvDKifCuNMejRef6k=";
  };
}
