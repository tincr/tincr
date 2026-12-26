{
  description = "Android toolchain pin, kept out of the lock files of tincr users";

  # Only the lock file is used, see fenixFor in ../../flake.nix.
  inputs.fenix = {
    url = "github:nix-community/fenix";
    flake = false;
  };

  outputs = _: { };
}
