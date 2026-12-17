{ agentPkgs }:
{
  claude = import ./claude-code.nix {
    inherit agentPkgs;
  };

  crush = import ./crush.nix {
    inherit agentPkgs;
  };
}
