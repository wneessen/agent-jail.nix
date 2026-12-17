{
  description = "Base bubblewrap jail for coding agents (claude-code, crush, or others)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    jail-nix.url = "sourcehut:~alexdavid/jail.nix";
    llm-agents.url = "github:numtide/llm-agents.nix";
  };

  outputs =
    {
      self,
      nixpkgs,
      jail-nix,
      llm-agents,
      ...
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      lib.mkJailedAgent = import ./lib/mk-jailed-agent.nix { inherit jail-nix llm-agents; };

      packages = forAllSystems (pkgs: rec {
        claude = self.lib.mkJailedAgent {
          inherit pkgs;
          agent = "claude";
          allowedDomains = [
            "anthropic.com"
            "claude.ai"
            "claude.com"
          ];
        };
        crush = self.lib.mkJailedAgent {
          inherit pkgs;
          agent = "crush";
          allowedDomains = [ "api.anthropic.com" ];
        };
        default = crush;
      });

      devShells = forAllSystems (pkgs: rec {
        claude = pkgs.mkShell {
          packages = [
            pkgs.nixd
            self.packages.${pkgs.stdenv.hostPlatform.system}.claude
          ];
        };
        crush = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.crush ];
        };
        default = crush;
      });

      templates = {
        python = {
          path = ./templates/python;
          description = "Python project with jailed agent";
        };
        go = {
          path = ./templates/go;
          description = "Go project with jailed agent";
        };
      };
    };
}
