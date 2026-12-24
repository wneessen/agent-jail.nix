{
  agentPkgs,
  coreutils,
  jq,
  readOnlyCredentials ? false,
}:
{
  claude = import ./claude-code.nix {
    inherit
      agentPkgs
      coreutils
      jq
      readOnlyCredentials
      ;
  };

  crush = import ./crush.nix {
    inherit agentPkgs;
  };
}
