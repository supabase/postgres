{ inputs, ... }:
{
  perSystem =
    { system, ... }:
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfree = true;
        overlays = [
          (
            final: prev: {
              # pre-commit's test suite pulls in dotnet-sdk, which depends on tzdata.
              # dotnet-sdk fails to build with
              # > The specified version string '7.1.2.71102' does not conform to the recommended format - major.minor.build.revision
              # 1102 looks like the current date (when CI tried to build and failed...), on 10/31 the revision was 71031.
              pre-commit = prev.pre-commit.overridePythonAttrs {
                doCheck = false;
                preCheck = "";
                # pytestCheckPhase runs as a preDist phase regardless of doCheck, and its
                # flags include --forked (pytest-forked), which isn't available here.
                dontUsePytestCheck = true;
              };
              pythonPackagesExtensions =
                prev.pythonPackagesExtensions
                ++ final.lib.optionals prev.stdenv.hostPlatform.isDarwin [
                  (_pyFinal: pyPrev: {
                    # test_timeout expects regex's timeout= to fire on a busy-wait callback; it doesn't on darwin.
                    backrefs = pyPrev.backrefs.overridePythonAttrs (old: {
                      disabledTests = (old.disabledTests or [ ]) ++ [ "test_timeout" ];
                    });
                    # setproctitle's fork tests segfault on darwin, skip them for now since linux is still good; skip them.
                    setproctitle = pyPrev.setproctitle.overridePythonAttrs { doCheck = false; };
                    uvloop = pyPrev.uvloop.overridePythonAttrs (old: {
                      disabledTests = (old.disabledTests or [ ]) ++ [ "test_cancel_post_init" ];
                    });
                  })
                ];
              # node's test suite fails on darwin
              nodejs = prev.nodejs.overrideAttrs { doCheck = !prev.stdenv.hostPlatform.isDarwin; };
              # its tests need the vsock_loopback kernel module, which the aarch64 builders lack
              vhost-device-vsock = prev.vhost-device-vsock.overrideAttrs { doCheck = false; };
            }
          )
          (
            let
              # Provide older versions of packages required by some extensions
              oldstable = import inputs.nixpkgs-oldstable { inherit system; };
              nixos2211 = import inputs.nixpkgs-2211 { inherit system; };
            in
            _final: _prev: {
              v8_oldstable = oldstable.v8;
              clang11 = nixos2211.clang;
            }
          )
        ];
      };
    };
}
