{
  description = "Basic jailed coding agent without language tooling";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    agent-jail.url = "github:wneessen/agent-jail.nix";
  };

  outputs =
    {
      nixpkgs,
      flake-utils,
      agent-jail,
      ...
    }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (
      system:
      let
        pkgs = import nixpkgs { inherit system; };

        claude = agent-jail.lib.mkJailedAgent {
          inherit pkgs;
          agent = "claude";
          allowedDomains = [
            # additional domains
          ];
        };

        crush = agent-jail.lib.mkJailedAgent {
          inherit pkgs;
          agent = "crush";
          allowedDomains = [
            ## crush allows no domains by default, add your LLM provider here
            ## e. g.
            # "api.anthropic.com"
          ];
        };
      in
      {
        packages = {
          inherit claude crush;
          default = crush;
        };

        devShells.default = pkgs.mkShell {
          packages = [
            claude
            crush
          ];
        };
      }
    );
}
