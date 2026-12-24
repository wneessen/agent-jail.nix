{
  description = "Base bubblewrap jail for coding agents (claude-code, crush, or others)";

  inputs = {
    jail-nix.url = "sourcehut:~alexdavid/jail.nix";
    llm-agents.url = "github:numtide/llm-agents.nix";
  };

  outputs =
    {
      self,
      jail-nix,
      llm-agents,
      ...
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems =
        f:
        builtins.listToAttrs (
          map (system: {
            name = system;
            value = f system;
          }) systems
        );
    in
    {
      lib.mkJailedAgent = import ./lib/mk-jailed-agent.nix { inherit jail-nix llm-agents; };

      checks = forAllSystems (
        system:
        import ./tests {
          pkgs = llm-agents.inputs.nixpkgs.legacyPackages.${system};
          inherit jail-nix;
          inherit (self.lib) mkJailedAgent;
        }
      );

      templates = {
        base = {
          path = ./templates/base;
          description = "Basic jailed agent without language tooling";
        };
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
