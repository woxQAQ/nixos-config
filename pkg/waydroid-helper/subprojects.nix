{ fetchFromGitHub }:
{
  # Kept separate from default.nix so pkg/waydroid-helper/update.nu can continue
  # updating the single main tarball hash unambiguously.
  casilda = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "casilda";
    rev = "46e8dd89264a9f5fa9568646c0c0748bb136c8ae";
    hash = "sha256-PdQqo9SU6GsNO/vtIPcGd/HV65bRtfMqe5x+HAnIsnE=";
  };

  libmanette = fetchFromGitHub {
    owner = "waydroid-helper";
    repo = "libmanette";
    rev = "f04d4ebaac8043dc54570769f441ef421ba7042a";
    hash = "sha256-CO0qwtvckCrRv7ojiA0u9OhABvmvDKifCuNMejRef6k=";
  };
}
