{ agentPkgs }:
{
  package = agentPkgs.crush;
  domains = [ ];
  options =
    c: with c; [
      (try-readwrite (noescape "~/.config/crush"))
      (try-readwrite (noescape "~/.local/share/crush"))
      (set-env "CRUSH_DISABLE_PROVIDER_AUTO_UPDATE" "1")
      (set-env "CRUSH_DISABLE_METRICS" "1")
      (try-fwd-env "ANTHROPIC_API_KEY")
      (try-fwd-env "OPENAI_API_KEY")
      (try-fwd-env "OPENROUTER_API_KEY")
    ];
}
