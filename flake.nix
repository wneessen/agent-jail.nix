{
  description = "Base bubblewrap jail for coding agents (claude-code, crush, or others)";

  inputs = {
    jail-nix.url = "sourcehut:~alexdavid/jail.nix";
    llm-agents.url = "github:numtide/llm-agents.nix";
  };

  outputs =
    {
      jail-nix,
      llm-agents,
      ...
    }:
    {
      lib.mkJailedAgent = import ./lib/mk-jailed-agent.nix { inherit jail-nix llm-agents; };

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
