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
      pkgCacheHash = "sha256-Unpsa7tw9RFnWZl5ysICuc188EoNPswnbmJ/mWwYH98=";

      # Open pi32v2 LLVM toolchain (clang + ld.lld + picolibc), pinned release.
      # Used only to compile Blood's emitted LLVM IR for the FM-1; the emulator
      # itself does not depend on it.
      pi32v2Llvm =
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          table = {
            aarch64-darwin = {
              asset = "macos-arm64";
              hash = "sha256-mDJ9PczD6hICHtJHOpH3C0bHVzTzwbkc5RNWp+lWXyI=";
            };
            x86_64-darwin = {
              asset = "macos-x64";
              hash = "sha256-NA5i091l3sKkeQDtN5XyU2vP3cCnZXsTTOsBlaxvjFc=";
            };
            x86_64-linux = {
              asset = "linux-x64";
              hash = "sha256-GFc8EtgLnJTWm1qXfmoflx2MeXKe7JWKe/iC/m01qYM=";
            };
            aarch64-linux = {
              asset = "linux-arm64";
              hash = "sha256-QnXMKEct9u/0RuFPS5EI5otLb2f0oIsyJjbPHHQzG/s=";
            };
          };
          info =
            table.${system}
              or (throw "pi32v2-llvm: no prebuilt release for ${system}");
        in
        pkgs.stdenvNoCC.mkDerivation {
          pname = "pi32v2-llvm";
          version = "23.1.8-6";
          src = pkgs.fetchurl {
            url = "https://github.com/tidelands/pi32v2-llvm/releases/download/pi32v2-23.1.8-6/pi32v2-llvm-23.1.8-6-${info.asset}.tar.xz";
            hash = info.hash;
          };
          dontUnpack = true;
          installPhase = ''
            mkdir -p $out
            tar -xJf $src --strip-components=1 -C $out
          '';
          # Prebuilt toolchain; keep its Mach-O/ELF files untouched.
          dontFixup = true;
        };
    in
    {
      packages = forEach (
        pkgs: system:
        let
          fm1 = blood-nix.lib.${system}.mkBloodPackage {
            pname = "fm1-emulator";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1"; entry = "emulator.main"; } ];
            # Host compiler: LLVM 22 (see docs/emulator/README.md, LLVM: stay current).
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          };
          window = blood-nix.lib.${system}.mkBloodPackage {
            pname = "fm1-window";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1-window"; entry = "window.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
            # Workspace-wide lint currently has unrelated emulator warnings;
            # window itself lints clean (run `blood lint window`).
            doLint = false;
          };
          firmware-blink = pkgs.stdenvNoCC.mkDerivation {
            pname = "fm1-firmware-blink";
            version = "0.1.0";
            src = ./.;
            nativeBuildInputs = [
              fm1
              blood-nix.packages.${system}.blood
              (pi32v2Llvm system)
            ];
            buildPhase = ''
              runHook preBuild
              export HOME=$TMPDIR
              export BLOOD_CACHE_DIR=$TMPDIR/blood-cache
              export BLOOD_PKG_CACHE=$TMPDIR/blood-pkgs
              export BLOOD_OFFLINE=1
              export BLOOD_TOOLCHAIN=local
              cp -r ${fm1.passthru.pkgCache}/cache "$BLOOD_PKG_CACHE"
              chmod -R u+w "$BLOOD_PKG_CACHE"
              fm1 fw build firmware.blink.entry --out "$TMPDIR/fwout" --fwsc \
                --blood ${blood-nix.packages.${system}.blood}/bin/blood \
                --toolchain ${pi32v2Llvm system}
              mkdir -p "$out"
              cp "$TMPDIR/fwout/fw.elf" "$TMPDIR/fwout/fw.bin" "$TMPDIR/fwout/fw.fwsc" "$out/"
              runHook postBuild
            '';
            dontInstall = true;
            dontFixup = true;
          };
        in
        {
          default = fm1;
          inherit window firmware-blink;
          pi32v2-llvm = pi32v2Llvm system;
        }
      );

      checks = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkBloodTest {
            pname = "blood-fm1";
            version = "0.1.0";
            src = ./.;
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          };
          window = blood-nix.lib.${system}.mkBloodPackage {
            pname = "fm1-window";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1-window"; entry = "window.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
            # Workspace-wide lint currently has unrelated emulator warnings;
            # window itself lints clean (run `blood lint window`).
            doLint = false;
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
            packages = [ (pi32v2Llvm system) ];
            extraEnv = {
              FM1_PI32V2_LLVM = "${pi32v2Llvm system}";
            };
          };
        }
      );

      formatter = forEach (pkgs: _: pkgs.nixfmt);
    };
}
