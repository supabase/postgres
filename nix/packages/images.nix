{
  perSystem =
    {
      lib,
      pkgs,
      self',
      ...
    }:
    let
      mkStamped = pkgs.callPackage ./mk-stamped.nix { };
      makeAmiTestStamp =
        version:
        pkgs.callPackage ./ami-test-stamp.nix {
          inherit mkStamped;
          inherit (self'.packages) build-ami publish-ami;
          nix-store-paths = self'.packages."nix-store-paths-${version}";
          postgresMajorVersion = version;
        };
      makeQemuImageTestStamp =
        version:
        pkgs.callPackage ./qemu-image-test-stamp.nix {
          inherit mkStamped;
          inherit (self'.packages) build-qemu-image;
          nix-store-paths = self'.packages."nix-store-paths-${version}";
          postgresMajorVersion = version;
        };
    in
    {
      packages = {
        ami-test-stamp-15 = makeAmiTestStamp "15";
        ami-test-stamp-17 = makeAmiTestStamp "17";
        ami-test-stamp-orioledb-17 = makeAmiTestStamp "orioledb-17";
        build-ami = pkgs.callPackage ./build-ami { };
        publish-ami = pkgs.callPackage ./publish-ami { };
        build-qemu-image = pkgs.callPackage ./build-qemu-image { };
        qemu-image-stamp-17 = makeQemuImageTestStamp "17";
      };
      legacyPackages = lib.optionalAttrs pkgs.stdenv.isLinux {
        inherit (self'.packages) build-ami build-qemu-image publish-ami;
      };
    };
}
