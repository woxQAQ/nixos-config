{ fetchFromGitHub }:
{
  # Meson wrap subprojects; pkg/waydroid-helper/update.nu syncs these pins from
  # each release's subprojects/*.wrap files alongside default.nix.
  casilda = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "casilda";
    rev = "ae58da1a58a3c5b04362d2e04ce207094baf0815";
    hash = "sha256-/idQO6RICn8qLKFLiB7qMMfHNQ+OCS0u7LHsUvMoPuY=";
  };

  libmanette = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "libmanette";
    rev = "f04d4ebaac8043dc54570769f441ef421ba7042a";
    hash = "sha256-CO0qwtvckCrRv7ojiA0u9OhABvmvDKifCuNMejRef6k=";
  };
}
