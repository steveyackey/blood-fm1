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

      # Blood 0.0.30 confines external-package FFI C sources to the package
      # root plus compiler/SDK header roots. Nix's llvmPackages.clang-unwrapped
      # has no lib/clang in its bin prefix (resource headers live in clang.lib,
      # runtime libs in compiler-rt-libc), and the Nix apple-sdk symlinks a few
      # usr/include headers (cups, ncurses, libiconv) into other store paths.
      # Wrap clang so its headers and runtime libraries live under one prefix
      # and mirror the SDK's symlinked headers as real files under
      # $out/include/fixups; SDKROOT points Blood at that SDK tree.
      bloodClang =
        pkgs:
        let
          clang = pkgs.llvmPackages_22.clang-unwrapped;
          compilerRt = pkgs.llvmPackages_22.compiler-rt-libc;
          sdk = "${pkgs.apple-sdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
          major = pkgs.lib.versions.major clang.version;
        in
        pkgs.runCommand "clang-${clang.version}-blood"
          {
            nativeBuildInputs = [ pkgs.makeWrapper ];
            passthru = { inherit (clang) version; };
          }
          ''
            mkdir -p $out/bin $out/lib/clang/${major} $out/include/fixups
            cp -r ${clang.lib}/lib/clang/${major}/include $out/lib/clang/${major}/
            chmod -R u+w $out/lib/clang/${major}/include
            ln -s ${compilerRt}/lib $out/lib/clang/${major}/lib
            # Dereference SDK headers that are store symlinks; preserve relative
            # symlinks inside copied directories (e.g. ncurses -> .).
            find "${sdk}/usr/include" -mindepth 1 -maxdepth 1 -type l -print | while IFS= read -r link; do
              target=$(readlink "$link")
              case "$target" in
                /nix/store/*)
                  name=$(basename "$link")
                  if [ -d "$link" ]; then
                    cp -R "$link/." "$out/include/fixups/$name/"
                  else
                    cp -L "$link" "$out/include/fixups/$name"
                  fi
                  ;;
              esac
            done
            chmod -R u+w $out/include
            makeWrapper "${clang}/bin/clang" $out/bin/clang \
              --add-flags "-resource-dir=$out/lib/clang/${major}" \
              --add-flags "-isysroot ${sdk}" \
              --add-flags "-I$out/include/fixups"
          '';
      darwinClangOverrides =
        pkgs: if pkgs.stdenv.hostPlatform.isDarwin then { clang = bloodClang pkgs; } else { };
      darwinExtraEnv =
        pkgs:
        if pkgs.stdenv.hostPlatform.isDarwin then
          {
            SDKROOT = "${pkgs.apple-sdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
          }
        else
          { };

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
          fm1 = blood-nix.lib.${system}.mkBloodPackage ({
            pname = "fm1-emulator";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1"; entry = "emulator.main"; } ];
            # Host compiler: LLVM 22 (see docs/emulator/README.md, LLVM: stay current).
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
          gen = blood-nix.lib.${system}.mkBloodPackage {
            pname = "fm1-gen";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "gen"; entry = "gen.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          };
          window = blood-nix.lib.${system}.mkBloodPackage ({
            pname = "fm1-window";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1-window"; entry = "window.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
            # Workspace-wide lint currently has unrelated emulator warnings;
            # window itself lints clean (run `blood lint window`).
            doLint = false;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
          sound-render = blood-nix.lib.${system}.mkBloodPackage ({
            pname = "fm1-sound-render";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "sound-render"; entry = "sound_render.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
          lofi-render = blood-nix.lib.${system}.mkBloodPackage ({
            pname = "fm1-lofi-render";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "lofi-render"; entry = "lofi_render.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
          studio = blood-nix.lib.${system}.mkBloodPackage ({
            pname = "fm1-studio";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1-studio"; entry = "studio.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
            # studio itself lints clean (`blood lint studio`); workspace-wide
            # lint currently has unrelated existing warnings.
            doLint = false;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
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
          firmware-lofi = pkgs.stdenvNoCC.mkDerivation {
            pname = "fm1-firmware-lofi";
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
              mkdir -p "$out"
              fm1 fw build lofi.main.entry --out "$TMPDIR/fw-lofi" --fwsc \
                --blood ${blood-nix.packages.${system}.blood}/bin/blood \
                --toolchain ${pi32v2Llvm system}
              cp "$TMPDIR/fw-lofi/fw.elf" "$out/lofi.elf"
              cp "$TMPDIR/fw-lofi/fw.bin" "$out/lofi.bin"
              cp "$TMPDIR/fw-lofi/fw.fwsc" "$out/lofi.fwsc"
              runHook postBuild
            '';
            dontInstall = true;
            dontFixup = true;
          };
          firmware-fw = pkgs.stdenvNoCC.mkDerivation {
            pname = "fm1-firmware-fw";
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
              mkdir -p "$out"
              for demo in screen_bars led_blink audio_tone button_tone sound_pad; do
                outdir="$TMPDIR/fw-$demo"
                fm1 fw build "fw.demo_$demo.entry" --out "$outdir" --fwsc \
                  --blood ${blood-nix.packages.${system}.blood}/bin/blood \
                  --toolchain ${pi32v2Llvm system}
                cp "$outdir/fw.elf" "$out/fw-$demo.elf"
                cp "$outdir/fw.bin" "$out/fw-$demo.bin"
                cp "$outdir/fw.fwsc" "$out/fw-$demo.fwsc"
              done
              runHook postBuild
            '';
            dontInstall = true;
            dontFixup = true;
          };
        in
        {
          default = fm1;
          inherit gen;
          inherit window sound-render lofi-render studio firmware-blink firmware-fw firmware-lofi;
          pi32v2-llvm = pi32v2Llvm system;
        }
      );

      checks = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkBloodTest ({
            pname = "blood-fm1";
            version = "0.1.0";
            src = ./.;
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
          window = blood-nix.lib.${system}.mkBloodPackage ({
            pname = "fm1-window";
            version = "0.1.0";
            src = ./.;
            programs = [ { name = "fm1-window"; entry = "window.main"; } ];
            llvmPackages = pkgs.llvmPackages_22;
            pkgCacheHash = pkgCacheHash;
            # Workspace-wide lint currently has unrelated emulator warnings;
            # window itself lints clean (run `blood lint window`).
            doLint = false;
          } // darwinClangOverrides pkgs // { extraEnv = darwinExtraEnv pkgs; });
        }
      );

      devShells = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkShell ({
            # Link the version-matched Blood agent skill into .claude/skills
            # and .agents/skills on shell entry.
            installSkill = true;
            llvmPackages = pkgs.llvmPackages_22;
            packages = [ (pi32v2Llvm system) ];
            extraEnv = {
              FM1_PI32V2_LLVM = "${pi32v2Llvm system}";
            } // darwinExtraEnv pkgs;
          } // darwinClangOverrides pkgs);
        }
      );

      formatter = forEach (pkgs: _: pkgs.nixfmt);
    };
}
