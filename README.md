# agent-jail.nix

A Nix flake that locks coding agents (Claude Code, Crush, or whatever you bring)
into a [bubblewrap](https://github.com/containers/bubblewrap) jail with an
enforced network allowlist.

The idea behind this flake is that, like many others, I do not trust AI agents
with having full access to my file system and network resources. The flake is based
on [this article](https://dev.to/andersonjoseph/how-i-run-llm-agents-in-a-secure-nix-sandbox-1899)
by [Anderson Joseph](https://dev.to/andersonjoseph).

## Features

- **Filesystem isolation**: built on [jail.nix](https://git.sr.ht/~alexdavid/jail.nix).
  The agent sees the current working directory, its own config files, and the Nix
  store paths it needs. Your home directory is replaced with an empty tmpfs.
- **Enforced network allowlist**: the jail has its own network namespace with no
  network access. The only way out is a Unix socket to a per-session
  [tinyproxy](https://tinyproxy.github.io/) on the host, which denies everything
  not on the allowlist. Domains are plain host names, and subdomains are included.
- **Agent presets**: Currently the flake provices two agent presents: `claude`
  (Claude Code) and `crush`, packaged by [llm-agents.nix](https://github.com/numtide/llm-agents.nix).
  But any other agent also works if you pass your own profile.
- **Per-project tooling**: you can pass your own `pkgs` (overlays included) and
  any extra packages. The base flake has no opinion on your Python, Go, or favourite
  programming language setup.
- **Concurrent sessions**: each session picks a random proxy port by default.
  You can use `proxyPort` to set a fixed one, if needed.
- **Custom CAs**: add internal root certificates to the bundle, or reuse the
  host's bundle.
- **Templates**: starter flakes for Python and Go projects are already included,
  and ready for you to use.
- **Default tools**: the jails include the following default tools:
  `bash`, `zsh`, `curl`, `git`, `jq`, `ripgrep`, `gnugrep`, `gawk`, `findutils`,
  `diffutils`, `ps`, `which`, `gzip`, `gnutar`, and `unzip`. This should be
  enough for any agent to perform default work.

## Requirements

- Works only on Linux (`x86_64-linux` or `aarch64-linux`), since bubblewrap does
  not run anywhere else.
- Nix with flakes enabled.
- Unprivileged user namespaces.
- bubblewrap 0.8.0 or newer

## Quick start

```sh
mkdir my-great-project && cd my-great-project
nix flake init -t github:wneessen/agent-jail.nix#python # alternatively use: #go
nix develop
jailed-crush
```

Always start the agent from the project directory. That directory is the only
one it can write to.

## Usage

Add the flake as an input and call `lib.mkJailedAgent` inside a devShell:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    agent-jail.url = "github:wneessen/agent-jail.nix";
  };

  outputs = { nixpkgs, flake-utils, agent-jail, ... }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };
      in
      {
        devShells.default = pkgs.mkShell {
          packages = [
            (agent-jail.lib.mkJailedAgent {
              inherit pkgs;
              agent = "claude";   # provides `jailed-claude`
            })
          ];
        };
      });
}
```

### Python with extra packages and a forwarded token

```nix
let
  pythonEnv = pkgs.python3.withPackages (ps: [ ps.requests ]);
in
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  agent = "claude";
  extraPkgs = [ pythonEnv ];
  allowedDomains = [ "api.example.com" ];
  extraOptions = c: [ (c.try-fwd-env "SERVICE_TOKEN") ];
}
```

### Go with persistent caches

```nix
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  agent = "claude";
  extraPkgs = [ pkgs.go pkgs.gofumpt pkgs.golangci-lint ];
  allowedDomains = [ "proxy.golang.org" "sum.golang.org" "github.com" ];
  extraOptions = c: with c; [
    (set-env "GOTOOLCHAIN" "local")
    (try-readwrite (noescape "~/go"))
    (try-readwrite (noescape "~/.cache/go-build"))
  ];
}
```

Create the cache directories first (`mkdir -p ~/go ~/.cache/go-build`).
`try-readwrite` will silently skip that paths, if it doesn't exist.

## Templates

### Claude Code

The `claude` preset doesn't mount all of `~/.claude`, only what Claude Code
needs to run (at least what I was able to find from documentation):

| Path                                    | Access     | Notes                                                      |
| --------------------------------------- | ---------- | ---------------------------------------------------------- |
| `~/.claude.json`                        | read-write | Per-project copy, see below                                |
| `~/.claude/.credentials.json`           | read-write | Login token, skipped if missing. See `readOnlyCredentials` |
| `~/.claude/settings.json`               | read-only  | Skipped if missing                                         |
| `~/.claude/CLAUDE.md`                   | read-only  | Skipped if missing                                         |
| `~/.claude/{agents,commands,skills}`    | read-only  | Skipped if missing                                         |
| `~/.claude/projects/<current project>/` | read-write | History and memory, created if missing                     |

Everything else in `~/.claude`, like the prompt history of other projects,
backups of `~/.claude.json`, caches and plugins, stays outside the jail. From
my testing, it seems that Claude Code recreates what it needs on the jail's
tmpfs, and that is discarded on exit.

#### Claude Code per-project config

`~/.claude.json` holds account and onboarding state, but also MCP servers and
settings for every project. If the jail mounted the host's file, a session in
one project could add MCP servers that start in another project's jail, or in
a Claude Code session outside of any jail. So each project gets its own copy in
`${XDG_STATE_HOME:-~/.local/state}/agent-jail/claude-json/`. On the first start
in a project, the copy is seeded from the host's `~/.claude.json` (or from `{}`
if that doesn't exist), keeping only the current project's entry under
`projects`. After that, the two files are independent. Changes made inside the
jail never reach the host's file, and later changes to the host's file are not
picked up. You can delete the project's copy to seed it again.

#### Claude Code credentials file

By default the credentials file is mounted read-write, so Claude Code can save
a refreshed OAuth token from inside the jail. Unlike `~/.claude.json`, there is
no per-project copy of the credentials file. Its single copy is shared by every
jail and by Claude Code outside the jail. A token refreshed in one jail is
therefore used everywhere, but an agent that overwrites or empties the file
also breaks the login everywhere.

To keep the agent from touching your login, there is an optional
`readOnlyCredentials = true` parameter you can set:

```nix
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  agent = "claude";
  readOnlyCredentials = true;
}
```

Please note that if set to `true` Claude Code will not be able to
save a refreshed OAuth token from inside the jail. When the stored
access token expires, a long session may stop working until you
run `claude` outside the jail to refresh it.

`CLAUDE_CODE_OAUTH_TOKEN` avoids both problems and remains the most
reliable option for long sessions.

Read-only paths keep the agent from changing your settings, hooks or
instructions for sessions outside the jail. To use plugins, or to go
back to mounting the whole directory, add it in `extraOptions`:

```nix
extraOptions = c: with c; [
  (try-readonly (noescape "~/.claude/plugins"))
  # or simply everything with full access
  # (readwrite (noescape "~/.claude"))
];
```

### Crush

The `crush` preset allows no domains by default, so add your LLM provider's API
host:

```nix
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  agent = "crush";
  allowedDomains = [ "api.anthropic.com" "privatemode.example.company" ];
}
```

The preset already forwards `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, and `OPENROUTER_API_KEY`
if they are set. It also disables Crush's provider auto-update and metrics.

### Internal services with a private CA

```nix
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  agent = "claude";
  allowedDomains = [ "foo.example.company" ];
  # alternatively: useHostCaBundle = true;
  extraCaCerts = [ ./certs/internal-root.pem ];
}
```

### Restricting paths in the working directory

By default the agent can read and write everything inside the current working
directory with all its sub-directories. The flake adds three combinators to
change that for single files or whole directories. You can use them in
`extraOptions`, or in the `options` of your own agent profile:

```nix
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  agent = "claude";
  extraOptions = c: with c; [
    # .git is marked read-only. That results in `git log/diff/status` still
    # working, but commits don't
    (cwd-readonly ".git")
    # .env and secrets/ are not visible to the agent
    (cwd-hide ".env")
    (cwd-hide "secrets")
    # secrets/public is visible and can be written to
    (cwd-readwrite "secrets/public")
  ];
}
```

- `cwd-readwrite`: the path can be read and written. This is the default for
  everything in the working directory, so it's only useful below a path that
  is read-only or hidden.
- `cwd-readonly`: the path can be read, but not changed.
- `cwd-hide`: a directory is replaced by an empty, read-only directory, while
  a file is covered by `/dev/null`, so opening it fails.

Paths are relative to the directory the agent is started from. A deeper path
overrides a shallower one, no matter in which order they are listed, as you
can see in the example above with `secrets/` and `secrets/public`. `"."`
represents the working directory itself, so you can make everything read-only
and allow writes to a few paths:

```nix
extraOptions = c: with c; [
  (cwd-readonly ".")
  (cwd-readwrite "src")
];
```

Notes:

- Paths that don't exist when the agent starts are skipped. The agent can then
  create them, following the access of the paths parent directory.
- If a path is a symlink (or lies inside one), the jail will refuse to start,
  because restricting a link would leave its target untouched.
- Absolute paths, paths with `..`, and setting the same path with two
  different combinators are rejected when the flake is evaluated.

### Bring your own agent

```nix
agent-jail.lib.mkJailedAgent {
  inherit pkgs;
  name = "jailed-myagent";
  agent = {
    package = pkgs.myagent; # must have a meta.mainProgram
    domains = [ "api.example.com" ];
    options = c: [ (c.readwrite (c.noescape "~/.config/myagent")) ];
  };
}
```

## Options

| Argument              | Default            | Description                                                                |
| --------------------- | ------------------ | -------------------------------------------------------------------------- |
| `pkgs`                | (required)         | Your nixpkgs instance, overlays included                                   |
| `agent`               | `"crush"`          | `"claude"`, `"crush"`, or `{ package; domains; options; }`                 |
| `name`                | `"jailed-<agent>"` | Name of the resulting command                                              |
| `extraPkgs`           | `[ ]`              | Additional packages available inside the jail                              |
| `allowedDomains`      | `[ ]`              | Host names to allow (subdomains included), added to the preset's domains   |
| `extraOptions`        | `c: [ ]`           | Extra jail.nix and `cwd-*` combinators. `c` is `jail.combinators`          |
| `proxyPort`           | `null`             | Fixed host port for tinyproxy. `null` picks a random one                   |
| `extraCaCerts`        | `[ ]`              | PEM files added to the CA bundle                                           |
| `useHostCaBundle`     | `false`            | Bind the host's `/etc/ssl/certs/ca-certificates.crt` into the jail instead |
| `hideProcSys`         | `true`             | Cover `/proc/sys` with an empty, read-only tmpfs                           |
| `readOnlyCredentials` | `false`            | `claude` preset: mount `~/.claude/.credentials.json` read-only             |

## How it works

1. On the host, a [tinyproxy](https://tinyproxy.github.io/) instance starts on
   `127.0.0.1` with a deny-by-default filter built from the allowlist. `socat`
   exposes it as a Unix socket in a temporary directory.
2. Only the socket is bind-mounted (read-only) into the jail at
   `/run/agent-proxy/proxy.sock`. The proxy config stays outside the jail, and
   the agent can't replace the socket.
3. Inside the jail, socat listens on `127.0.0.1:3128` and forwards to the socket.
   `HTTP_PROXY`, `HTTPS_PROXY`, and their lowercase variants point there.
4. When the jail exits, the proxy and socket are cleaned up.

## Development

Run the test suite with:

```sh
nix flake check -L
```

The tests live in `tests/`. `tests/eval.nix` holds pure evaluation tests
(argument validation, presets) and `tests/wrapper.nix` builds jailed
wrappers with a fake `bwrap` that records its arguments, so the runtime
logic (proxyallowlist, `~/.claude.json` seeding, working directory access)
runs inside the Nix build sandbox without needing user namespaces. A single
test can be built with e.g. `nix build -L .#checks.x86_64-linux.wrapper-cwd-access`.

To try a template against a local checkout, override the input:

```sh
nix run .#claude --override-input agent-jail path:/path/to/agent-jail.nix
```

## Limitations

- **HTTP(S) only.** There is no DNS and no direct network inside the jail.
  Anything that ignores `HTTPS_PROXY` simply fails, including SSH, `git@`
  remotes, `ping`, and `dig`. HTTPS tunnels are limited to port 443.
- **Host names, not URLs.** For HTTPS, the proxy only sees the target host.
  You can't allow just one path.
- **Allowed is allowed.** If you allow `github.com`, the agent can push to any
  repository your credentials can reach. The allowlist limits where data goes,
  not what happens there.
- **The startup check is a 0.2 second sleep.** On a heavily loaded machine it
  can report success for a proxy that is about to fail. For now it works, but
  is not ideal. At a later point I'll probably come up with a better solution.
- **No nested user namespaces.** The jail starts bubblewrap with
  `--disable-userns`, so nothing inside it can create a user namespace of its
  own. That takes away a common entry point for kernel exploits, but it also
  means tools that sandbox themselves with user namespaces don't work inside
  the jail.
- **Caches don't survive.** The home directory is a tmpfs. Mount cache
  directories through `extraOptions` if you care.
- **Log in outside the jail.** For the `claude` preset, log in outside the jail
  first, or use `CLAUDE_CODE_OAUTH_TOKEN`: a login made inside the jail is lost
  when it exits if `~/.claude/.credentials.json` doesn't exist yet (or if
  `readOnlyCredentials = true`). Running Claude Code once outside the jail
  also means the per-project copy of `~/.claude.json` starts with your
  onboarding already done.

Most importantly, please note that this is only a layer of defense, not a security
audit. If your threat model involves a determined attacker, please make sure
that you know what you're doing. This might not fulfill your security requirements.
It's also built to my best understanding of linux isolation and bubblewrap. This
does not mean that it is a perfect solution. Please evaluate and test the flake
before giving any Agent access to sensitive data.

## Credits

- [Anderson Joseph](https://dev.to/andersonjoseph/) provided the idea and
  the starting point for the base flake.
- [jail.nix](https://git.sr.ht/~alexdavid/jail.nix) by Alex David does the
  heavy-lifting for the nix-jail.
- [llm-agents.nix](https://github.com/numtide/llm-agents.nix) by Numtide provides
  a great integration for LLM agents in nix.
- [bubblewrap](https://github.com/containers/bubblewrap) is the basis for the whole
  jailing process.
- [tinyproxy](https://tinyproxy.github.io/) and
  [socat](http://www.dest-unreach.org/socat/) add the http/https proxy layer.

## License

MIT. See [LICENSE](LICENSE).
