{
  pkgs,
  jail-nix,
  mkJailedAgent,
}:
let
  system = pkgs.stdenv.hostPlatform.system;

  fakeAgent = name: pkgs.writeShellScriptBin name ''echo "fake ${name} $*"'';

  testMkJailedAgent = import ../lib/mk-jailed-agent.nix {
    inherit jail-nix;
    llm-agents.packages.${system} = {
      claude-code = fakeAgent "claude";
      crush = fakeAgent "crush";
    };
  };
in
{
  eval = import ./eval.nix { inherit pkgs mkJailedAgent testMkJailedAgent; };
}
// import ./wrapper.nix { inherit pkgs testMkJailedAgent; }
