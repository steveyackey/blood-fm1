{
  description = "FM-1 emulator and custom firmware, in Blood";

  inputs = {
    blood-nix.url = "github:steveyackey/blood-nix";
    nixpkgs.follows = "blood-nix/nixpkgs";
  };

  outputs =
    {
      self,
      blood-nix,
      nixpkgs,
    }:
    let
      systems = builtins.attrNames blood-nix.packages;
      forEach = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system} system);
    in
    {
      packages = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkBloodPackage {
            pname = "fm1-emulator";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1"; entry = "emulator.main"; } ];
            # Host compiler: LLVM 22 (see docs/emulator/README.md, LLVM: stay current).
            llvmPackages = pkgs.llvmPackages_22;
            # After `blood pkg add` creates package.lock, build once with
            # `pkgCacheHash = pkgs.lib.fakeHash;`, then paste the hash Nix prints.
            # pkgCacheHash = "sha256-…";
          };
        }
      );

      checks = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkBloodTest {
            pname = "blood-fm1";
            version = "0.1.0";
            src = ./.;
            llvmPackages = pkgs.llvmPackages_22;
          };
        }
      );

      devShells = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkShell {
            # Link the version-matched Blood agent skill into .claude/skills
            # and .agents/skills on shell entry.
            installSkill = true;
            llvmPackages = pkgs.llvmPackages_22;
          };
        }
      );

      formatter = forEach (pkgs: _: pkgs.nixfmt);
    };
}
