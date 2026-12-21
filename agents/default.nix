{ agentPkgs, coreutils }:
{
  claude = import ./claude-code.nix {
    inherit agentPkgs coreutils;
  };

  crush = import ./crush.nix {
    inherit agentPkgs;
  };
}
