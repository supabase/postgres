{ inputs, ... }:
{
  perSystem =
    { system, ... }:
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfree = true;
        overlays = [
          # Permanentish overlay
          # This one is for things that go into the overlay that we intend to keep along
          (final: _prev: {
            writeNushellApplication = final.callPackage ./packages/write-nushell-application.nix { };
          })

          # The rest of the overlays are more or less temporary.
          # They will go away when we update nixpkgs or drop something old (PG, extension, ...)

          # Patch tzdata to 2026f until nixpkgs catches up.
          # Drop once the pinned nixpkgs ships >= 2026f (the assertion below trips):
          # remove both the tzdata and the vde2 overrides in this overlay.
          #
          # vde2 is only here because of the tzdata override causing wolfssl to be rebuilt.
          # wolfssl's own test suite fails on the CI runners.
          # vde2 only uses wolfssl for vde_cryptcab, which the VM tests don't need, so build vde2 without it.
          (
            final: prev:
            let
              # renovate: datasource=github-tags depName=tzdata packageName=eggert/tz
              version = "2026f";
            in
            {
              tzdata = prev.tzdata.overrideAttrs (
                old:
                assert final.lib.assertMsg (
                  # Versions are <year><letter>, so plain string ordering is chronological.
                  old.version < version
                ) "nixpkgs tzdata ${old.version} is not older than ${version}; remove the tzdata override";
                {
                  inherit version;
                  # 2026f no longer installs share/zoneinfo-posix or share/zoneinfo-leaps (no more leap seconds)
                  # patch old.postInstall so it doesn't fail when not found
                  postInstall =
                    builtins.replaceStrings
                      [
                        "rm $out/share/zoneinfo-posix\n"
                        "mv $out/share/zoneinfo-leaps $out/share/zoneinfo/right\n"
                      ]
                      [
                        ""
                        ""
                      ]
                      old.postInstall;
                  # now.ck fails for builds after 2026-11-01 because zonenow.tab lists zones that became identical.
                  # Run it at the release time, same as https://github.com/NixOS/nixpkgs/pull/582577.
                  # Remove this preCheck, and the whole tzdata override, once the pinned nixpkgs includes that PR.
                  # https://lists.iana.org/hyperkitty/list/tz@iana.org/message/WCIAEEDCPA5HT3LLJK6YQ6FH7ND5ORIK/
                  preCheck = ''
                    release_time_t=$(date -d "$(awk '/^Release /{print $4, $5, $6; exit}' NEWS)" +%s)
                    checkFlagsArray+=("CHECK_NOW_TIMESTAMP=$release_time_t")
                  '';
                  srcs = [
                    (final.fetchurl {
                      url = "https://data.iana.org/time-zones/releases/tzdata${version}.tar.gz";
                      hash = "sha256-AbSpHOxRZ+1IwR6Kt48gSM6teM6UsMr8rQroxaMETT0=";
                    })
                    (final.fetchurl {
                      url = "https://data.iana.org/time-zones/releases/tzcode${version}.tar.gz";
                      hash = "sha256-WhjaATk2ee8lWSFNxodWP389BWkfb1i3+8AWbz55bNY=";
                    })
                  ];
                }
              );
              # nushell 0.111 turned pipefail on by default, so a failing command in the middle of a pipeline stops the script.
              # Drop this override once the pinned nixpkgs ships nushell >= 0.111 (the assertion trips).
              nushell =
                let
                  version = "0.111.0";
                  src = final.fetchFromGitHub {
                    owner = "nushell";
                    repo = "nushell";
                    tag = version;
                    hash = "sha256-/jS75aVUCLWDq3zw8yv2pUjUneyYSngfELuKfDQtqqA=";
                  };
                in
                assert final.lib.assertMsg (final.lib.versionOlder prev.nushell.version "0.111.0")
                  "nixpkgs nushell ${prev.nushell.version} already has pipefail by default; remove the nushell override";
                prev.nushell.overrideAttrs (old: {
                  inherit version src;
                  cargoDeps = final.rustPlatform.fetchCargoVendor {
                    inherit src;
                    name = "nushell-${version}-vendor";
                    hash = "sha256-7hXmBNvNRdO4pXfF7RNcPrB7BmKL/BWqjQoz6pB4P2A=";
                  };
                  # 0.117 links libgit2 and sqlite on every platform
                  buildInputs = old.buildInputs ++ [
                    final.libgit2
                    final.sqlite
                  ];
                  # The test suite changed between versions and some new tests fail in the sandbox
                  doCheck = false;
                });
              # packer 1.14.x pins go-m1cpu v0.1.5, which segfaults in its cgo init on Apple M5 (macOS 27),
              # so `packer fmt` (the treefmt hook) crashes. Fixed upstream in packer >= 1.16 (hashicorp/packer#13696).
              # Drop this override once the pinned nixpkgs ships packer >= 1.16 (the assertion trips).
              packer =
                assert final.lib.assertMsg (final.lib.versionOlder prev.packer.version "1.16.0")
                  "nixpkgs packer ${prev.packer.version} already has go-m1cpu >= 0.2; remove the packer override";
                prev.packer.overrideAttrs (old: {
                  patches = (old.patches or [ ]) ++ [ ./patches/packer-go-m1cpu-0.2.2.patch ];
                  vendorHash = "sha256-TN0gu+++fMyEepTurG3CmJhCZwjUF4leVt6bnylRwWI=";
                });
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
              vde2 = prev.vde2.overrideAttrs (
                old:
                assert final.lib.assertMsg (
                  prev.tzdata.version < version
                ) "nixpkgs tzdata ${prev.tzdata.version} is not older than ${version}; remove the vde2 override";
                {
                  buildInputs = final.lib.remove final.wolfssl old.buildInputs;
                  configureFlags = (old.configureFlags or [ ]) ++ [ "--disable-cryptcab" ];
                }
              );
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
