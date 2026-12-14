{
  description = "desk — projects, templates, and coding agents";

  nixConfig = {
    extra-substituters = [ "https://cache.bresilla.com/bresilla" ];
    extra-trusted-public-keys = [ "bresilla:zsecaZYIrjCJQS4AuGPmEVU5PRkiMmB/Mds3KaCzTvE=" ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs?rev=4c1018dae018162ec878d42fec712642d214fdfa";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    { nixpkgs, flake-utils, ... }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };

        buildEnv = {
          LUA_DEV = pkgs.lua5_4;
          LUA_MUSL = pkgs.pkgsMusl.lua5_4;
          MUSL_DEV = pkgs.musl.dev;
        };

        buildTools = [
          pkgs.nim
          pkgs.nimble
          pkgs.gcc
          pkgs.binutils
          pkgs.file
          pkgs.pkg-config
        ];

        bobabrew = pkgs.fetchurl {
          url = "https://github.com/bresilla/bobabrew/archive/b88ebcfe82f5bdfd03044b318ff013f0526e23a0.tar.gz";
          hash = "sha256-X/kfDh1FowuBhkPPqzSJ7IhA8IvDsTqroAU4YICI5iM=";
        };

        desk = pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "desk";
          version = builtins.head (builtins.match ".*version[[:space:]]*=[[:space:]]*\"([^\"]+)\".*" (builtins.readFile ./desk.nimble));
          src = pkgs.lib.cleanSource ./.;
          nativeBuildInputs = [ pkgs.nim ];
          DESK_LUA = pkgs.pkgsMusl.lua5_4;
          buildPhase = ''
            runHook preBuild
            export HOME=$TMPDIR
            mkdir -p "$TMPDIR/bobabrew"
            tar -xf ${bobabrew} -C "$TMPDIR/bobabrew" --strip-components=1
            nim c -d:release --cc:gcc --noNimblePath --path:"$TMPDIR/bobabrew/src" \
              --gcc.exe:${pkgs.musl.dev}/bin/musl-gcc \
              --gcc.linkerexe:${pkgs.musl.dev}/bin/musl-gcc \
              --passL:-static --out:desk src/desk.nim
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            install -Dm755 desk $out/bin/desk
            mkdir -p $out/share/desk
            cp -r config/templates config/agents config/skills $out/share/desk/
            runHook postInstall
          '';
          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            export HOME=$TMPDIR/desk-home
            export XDG_CONFIG_HOME=$HOME/config
            export DESK_DATA=$HOME/data
            mkdir -p "$HOME"
            cd "$HOME"
            test "$($out/bin/desk --version)" = '${finalAttrs.version}'
            $out/bin/desk --help
            $out/bin/desk init --seed
            $out/bin/desk tui --snapshot | grep -F 'Projects:'
            $out/bin/desk template list --raw | grep -F fol
            $out/bin/desk template apply nim "$HOME/generated" --name cache_smoke --no-git
            test -f "$HOME/generated/cache_smoke.nimble"
            if readelf -l $out/bin/desk | grep -q INTERP; then exit 1; fi
            if readelf -d $out/bin/desk | grep -q NEEDED; then exit 1; fi
            runHook postInstallCheck
          '';
          meta = {
            description = "Projects, templates, and coding agents CLI";
            homepage = "https://github.com/termworks/desk";
            license = pkgs.lib.licenses.mit;
            mainProgram = "desk";
            platforms = pkgs.lib.platforms.linux;
          };
        });
      in
      {
        devShells.ci = pkgs.mkShell (buildEnv // { packages = buildTools; });

        devShells.default = pkgs.mkShell (buildEnv // {
          packages = buildTools ++ [
            pkgs.nimlsp
            pkgs.nimlangserver
            pkgs.git-cliff
            pkgs.clang
            pkgs.mold
          ];
        });
      } // (if builtins.elem system [ "x86_64-linux" "aarch64-linux" ] then {
        packages = { default = desk; inherit desk; };
        apps.default = { type = "app"; program = "${desk}/bin/desk"; };
        apps.desk = { type = "app"; program = "${desk}/bin/desk"; };
        checks.desk = desk;
      } else {})
    );
}
