{ agentPkgs, coreutils }:
let
  bin = "${coreutils}/bin";

  projectDir = ''
    claude_project="$HOME/.claude/projects/''${PWD//[^a-zA-Z0-9]/-}"
    ${bin}/mkdir -p "$claude_project"
    ${bin}/chmod 700 "$claude_project"
    RUNTIME_ARGS+=(--bind "$claude_project" "$claude_project")
  '';
in
{
  package = agentPkgs.claude-code;
  domains = [
    "anthropic.com"
    "claude.ai"
    "claude.com"
  ];
  options =
    c: with c; [
      (readwrite (noescape "~/.claude.json"))

      (try-readwrite (noescape "~/.claude/.credentials.json"))
      (try-fwd-env "CLAUDE_CODE_OAUTH_TOKEN")
      (try-fwd-env "ANTHROPIC_API_KEY")

      (try-readonly (noescape "~/.claude/settings.json"))
      (try-readonly (noescape "~/.claude/CLAUDE.md"))
      (try-readonly (noescape "~/.claude/agents"))
      (try-readonly (noescape "~/.claude/commands"))
      (try-readonly (noescape "~/.claude/skills"))

      (add-runtime projectDir)
    ];
}
