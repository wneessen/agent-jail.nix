{ agentPkgs }:
{
  package = agentPkgs.claude-code;
  domains = [
    "anthropic.com"
    "claude.ai"
    "claude.com"
  ];
  options =
    c: with c; [
      (readwrite (noescape "~/.claude"))
      (readwrite (noescape "~/.claude.json"))
    ];
}
