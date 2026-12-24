{
  agentPkgs,
  coreutils,
  jq,
  readOnlyCredentials ? false,
}:
let
  bin = "${coreutils}/bin";

  projectDir = ''
    claude_project="$HOME/.claude/projects/''${PWD//[^a-zA-Z0-9]/-}"
    ${bin}/mkdir -p "$claude_project"
    ${bin}/chmod 700 "$claude_project"
    RUNTIME_ARGS+=(--bind "$claude_project" "$claude_project")
  '';

  claudeJson = ''
    claude_json_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/agent-jail/claude-json"
    claude_json="$claude_json_dir/''${PWD//[^a-zA-Z0-9]/-}.json"
    if [ ! -e "$claude_json" ]; then
      ${bin}/mkdir -p "$claude_json_dir"
      ${bin}/chmod 700 "$claude_json_dir"
      claude_json_tmp=$(${bin}/mktemp "$claude_json_dir/.seed.XXXXXX")
      if [ -f "$HOME/.claude.json" ]; then
        if ! ${jq}/bin/jq --arg cwd "$PWD" \
          '.projects = ((.projects // {}) | with_entries(select(.key == $cwd)))' \
          "$HOME/.claude.json" > "$claude_json_tmp"; then
          ${bin}/rm -f "$claude_json_tmp"
          echo "agent-jail: could not parse $HOME/.claude.json, refusing to seed the per-project copy. Fix or remove the file and try again." >&2
          exit 1
        fi
      else
        echo '{}' > "$claude_json_tmp"
      fi
      ${bin}/mv -f "$claude_json_tmp" "$claude_json"
    fi
    RUNTIME_ARGS+=(--bind "$claude_json" "$HOME/.claude.json")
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
      (add-runtime claudeJson)

      ((if readOnlyCredentials then try-readonly else try-readwrite) (
        noescape "~/.claude/.credentials.json"
      ))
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
