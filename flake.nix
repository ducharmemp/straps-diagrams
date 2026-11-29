{
  description = "straps-diagrams — a show_diagram tool and prompt layer so a straps agent draws flow and sequence diagrams";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    straps.url = "git+https://github.com/ducharmemp/straps";
    straps.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, straps }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      mkDiagrams = pkgs: pkgs.vimUtils.buildVimPlugin {
        pname = "straps-diagrams";
        version = self.shortRev or self.dirtyShortRev or "dev";
        src = self;
        meta = {
          description = "Text flow and sequence diagrams in a split for straps.nvim agents";
          license = nixpkgs.lib.licenses.mit;
        };
      };

      mkTrynix = pkgs: pkgs.wrapNeovimUnstable pkgs.neovim-unwrapped {
        plugins = [ straps.packages.${pkgs.stdenv.hostPlatform.system}.default (mkDiagrams pkgs) ];
        waylandSupport = false;
        luaRcContent = ''require("straps").setup({}) require("straps_diagrams").setup({})'';
        wrapperArgs = [ "--prefix" "PATH" ":" (nixpkgs.lib.makeBinPath [ pkgs.curl pkgs.ripgrep ]) ];
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        straps-diagrams = mkDiagrams pkgs;
        trynix = mkTrynix pkgs;
        default = straps-diagrams;
      });

      overlays.default = final: prev: {
        vimPlugins = prev.vimPlugins // { straps-diagrams = mkDiagrams final; };
      };

      nixvimModules = rec {
        straps-diagrams = { lib, config, pkgs, ... }:
          let
            cfg = config.plugins.straps-diagrams;
          in
          {
            options.plugins.straps-diagrams = {
              enable = lib.mkEnableOption "straps-diagrams, diagrams for straps agents";
              package = lib.mkOption {
                type = lib.types.package;
                default = mkDiagrams pkgs;
                defaultText = lib.literalExpression ''straps-diagrams.packages.''${system}.default'';
                description = "The straps-diagrams plugin package.";
              };
              settings = lib.mkOption {
                type = with lib.types; attrsOf anything;
                default = { };
                example = {
                  label_width = 30;
                  split = "horizontal";
                };
                description = ''
                  Passed verbatim to require("straps_diagrams").setup(). See the
                  config table in lua/straps_diagrams/init.lua for every key.
                '';
              };
            };
            config = lib.mkIf cfg.enable {
              extraPlugins = [ cfg.package ];
              extraConfigLua = lib.mkAfter ''
                require("straps_diagrams").setup(${lib.generators.toLua { } cfg.settings})
              '';
            };
          };
        default = straps-diagrams;
      };

      checks = forAllSystems (pkgs: {
        tests = pkgs.stdenvNoCC.mkDerivation {
          name = "straps-diagrams-tests";
          src = self;
          nativeBuildInputs = [
            pkgs.neovim
            pkgs.luajitPackages.busted pkgs.luajitPackages.nlua
          ];
          dontBuild = true;
          doCheck = true;
          checkPhase = ''
            export HOME=$TMPDIR
            export XDG_DATA_HOME=$TMPDIR/data XDG_STATE_HOME=$TMPDIR/state XDG_CACHE_HOME=$TMPDIR/cache
            export STRAPS_ROOT=${straps}
            fail=0
            for t in tests/*_spec.lua; do
              echo "== $t"
              busted "$t" || fail=1
            done
            [ "$fail" = 0 ]
          '';
          installPhase = "touch $out";
        };
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.neovim
            pkgs.luajitPackages.busted pkgs.luajitPackages.nlua
          ];
          shellHook = ''
            export STRAPS_ROOT=''${STRAPS_ROOT:-${straps}}
          '';
        };
      });
    };
}
