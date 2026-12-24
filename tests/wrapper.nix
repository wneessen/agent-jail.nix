{
  pkgs,
  testMkJailedAgent,
}:
let
  inherit (pkgs) lib;

  fakeBwrap = pkgs.writeShellApplication {
    name = "bwrap";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
    ];
    text = ''
      out=''${BWRAP_OUT:?BWRAP_OUT must be set}
      mkdir -p "$out"
      printf '%s\n' "$@" > "$out/args"

      conf=""
      prev=""
      prev2=""
      for arg in "$@"; do
        if [ "$prev2" = --ro-bind ] && [ "$arg" = /run/agent-proxy/proxy.sock ]; then
          conf="$(dirname "$prev")/tinyproxy.conf"
        fi
        prev2=$prev
        prev=$arg
      done
      [ -n "$conf" ] || exit 0

      cp "$conf" "$out/tinyproxy.conf"
      port=$(awk '$1 == "Port" { print $2 }' "$conf")
      read -ra hosts <<< "''${BWRAP_PROBE:-}"
      for host in "''${hosts[@]}"; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 --noproxy "" \
          -x "http://127.0.0.1:$port" "http://$host/" || true)
        echo "$host $code" >> "$out/probes"
      done
    '';
  };

  fakePkgs = pkgs // {
    bubblewrap = fakeBwrap;
  };

  profile = {
    package = pkgs.hello;
    domains = [ "example.org" ];
    options = _: [ ];
  };

  mkTest =
    name:
    {
      jail ? { },
      script,
    }:
    let
      wrapper = testMkJailedAgent (
        {
          pkgs = fakePkgs;
          agent = profile;
        }
        // jail
      );
    in
    lib.nameValuePair "wrapper-${name}" (
      pkgs.runCommand "agent-jail-test-${name}"
        {
          nativeBuildInputs = with pkgs; [
            gawk
            jq
            socat
          ];
        }
        ''
          set -euo pipefail
          source ${./helpers.sh}

          export LANG=C.UTF-8 TERM=dumb
          export HOME=$TMPDIR/home
          export XDG_RUNTIME_DIR=$TMPDIR/run
          export BWRAP_OUT=$TMPDIR/bwrap-out
          JAIL=${lib.getExe wrapper}
          mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$TMPDIR/project"
          cd "$TMPDIR/project"
          mangled=''${PWD//[^a-zA-Z0-9]/-}

          ${script}

          echo "${name}: passed"
          touch $out
        ''
    );

  claudeJson = ''"$HOME/.local/state/agent-jail/claude-json/$mangled.json"'';
in
lib.listToAttrs [
  (mkTest "defaults" {
    script = ''
      run_jail
      assert_args --unshare-net
      assert_args --disable-userns
      assert_args --tmpfs /proc/sys --remount-ro /proc/sys
      assert_args --bind "$PWD" "$PWD"
      assert_args --setenv HTTPS_PROXY http://127.0.0.1:3128
      assert_args --setenv NO_PROXY localhost,127.0.0.1
      [ -f "$(arg_after --setenv SSL_CERT_FILE)" ] || fail "SSL_CERT_FILE does not exist"
      [ -f "$(arg_after --setenv NODE_EXTRA_CA_CERTS)" ] || fail "NODE_EXTRA_CA_CERTS does not exist"
      [[ "$(arg_after --setenv SSL_CERT_FILE)" == /nix/store/* ]] || fail "SSL_CERT_FILE is not the nix CA bundle"

      grep -qx 'FilterDefaultDeny Yes' "$BWRAP_OUT/tinyproxy.conf" || fail "proxy does not deny by default"
      grep -qx 'Listen 127.0.0.1' "$BWRAP_OUT/tinyproxy.conf" || fail "proxy does not listen on loopback only"

      for _ in $(seq 50); do
        [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ] && break
        sleep 0.1
      done
      [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ] || fail "proxy runtime dir was not cleaned up"
    '';
  })

  (mkTest "hide-proc-sys-off" {
    jail.hideProcSys = false;
    script = ''
      run_jail
      refute_args --tmpfs /proc/sys
    '';
  })

  (mkTest "proxy-allowlist" {
    jail.allowedDomains = [ "extra.test" ];
    script = ''
      export BWRAP_PROBE="example.org sub.example.org extra.test evil.test badexample.org example.org.evil.test exampleXorg"
      run_jail

      filter=$(awk -F'"' '$1 == "Filter " { print $2 }' "$BWRAP_OUT/tinyproxy.conf")
      printf '%s\n' '(^|\.)example\.org$' '(^|\.)extra\.test$' > expected
      diff -u expected "$filter" || fail "unexpected allowlist"

      assert_allowed example.org
      assert_allowed sub.example.org
      assert_allowed extra.test
      assert_blocked evil.test
      assert_blocked badexample.org
      assert_blocked example.org.evil.test
      assert_blocked exampleXorg
    '';
  })

  (mkTest "proxy-fixed-port" {
    jail.proxyPort = 34567;
    script = ''
      run_jail
      grep -qx 'Port 34567' "$BWRAP_OUT/tinyproxy.conf" || fail "proxy is not on the fixed port"
    '';
  })

  (mkTest "proxy-port-in-use" {
    jail.proxyPort = 34568;
    script = ''
      socat TCP-LISTEN:34568,bind=127.0.0.1,fork EXEC:true > /dev/null 2>&1 &
      blocker=$!
      for _ in $(seq 50); do
        socat -u /dev/null TCP:127.0.0.1:34568 2> /dev/null && break
        sleep 0.1
      done
      run_jail_fails "could not bind port 34568"
      kill "$blocker"
      [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ] || fail "proxy runtime dir was left behind"
    '';
  })

  (mkTest "host-ca-bundle" {
    jail.useHostCaBundle = true;
    script = ''
      grep -qE -- "--setenv SSL_CERT_FILE '?/run/agent-ca/ca-bundle.crt" "$JAIL" \
        || fail "SSL_CERT_FILE does not point to the host bundle"
      grep -qF -- '/run/agent-ca/ca-bundle.crt)' "$JAIL" \
        || fail "host bundle is not bound into the jail"
    '';
  })

  (mkTest "claude-fresh" {
    jail.agent = "claude";
    script = ''
      run_jail
      json=${claudeJson}
      jq -e '. == {}' "$json" > /dev/null || fail "seeded copy should be empty"
      assert_mode "$(dirname "$json")" 700
      assert_args --bind "$json" "$HOME/.claude.json"
      [ ! -e "$HOME/.claude.json" ] || fail "host ~/.claude.json should not be created"

      project="$HOME/.claude/projects/$mangled"
      assert_mode "$project" 700
      assert_args --bind "$project" "$project"

      creds="$HOME/.claude/.credentials.json"
      assert_args --bind-try "$creds" "$creds"
      assert_args --ro-bind-try "$HOME/.claude/settings.json" "$HOME/.claude/settings.json"
    '';
  })

  (mkTest "claude-seed" {
    jail.agent = "claude";
    script = ''
      jq -n --arg cwd "$PWD" \
        '{theme: "dark", projects: {($cwd): {a: 1}, "/other": {b: 2}}}' > "$HOME/.claude.json"
      cp "$HOME/.claude.json" host-before.json

      run_jail
      json=${claudeJson}
      jq -e --arg cwd "$PWD" \
        '.theme == "dark" and (.projects | keys) == [$cwd] and .projects[$cwd].a == 1' \
        "$json" > /dev/null || fail "seeded copy is wrong: $(cat "$json")"
      cmp -s host-before.json "$HOME/.claude.json" || fail "host ~/.claude.json was modified"

      echo '{"changed": true}' > "$HOME/.claude.json"
      run_jail
      jq -e '.theme == "dark"' "$json" > /dev/null || fail "existing copy was overwritten"
    '';
  })

  (mkTest "claude-seed-unparseable" {
    jail.agent = "claude";
    script = ''
      echo 'not json {' > "$HOME/.claude.json"
      run_jail_fails "could not parse"
      dir="$HOME/.local/state/agent-jail/claude-json"
      [ -z "$(ls -A "$dir")" ] || fail "leftovers in $dir: $(ls -A "$dir")"
    '';
  })

  (mkTest "claude-readonly-credentials" {
    jail = {
      agent = "claude";
      readOnlyCredentials = true;
    };
    script = ''
      run_jail
      creds="$HOME/.claude/.credentials.json"
      assert_args --ro-bind-try "$creds" "$creds"
      refute_args --bind-try "$creds" "$creds"
    '';
  })

  (mkTest "crush" {
    jail.agent = "crush";
    script = ''
      run_jail
      assert_args --setenv CRUSH_DISABLE_METRICS 1
      assert_args --bind-try "$HOME/.config/crush" "$HOME/.config/crush"
    '';
  })

  (mkTest "cwd-access" {
    jail.extraOptions = c: [
      (c.cwd-readonly ".")
      (c.cwd-readwrite "src")
      (c.cwd-hide "secrets")
      (c.cwd-hide ".env")
      (c.cwd-readonly "missing")
    ];
    script = ''
      mkdir src secrets
      touch .env
      run_jail
      assert_args --ro-bind "$PWD" "$PWD"
      assert_args --bind "$PWD/src" "$PWD/src"
      assert_args --tmpfs "$PWD/secrets"
      assert_args --remount-ro "$PWD/secrets"
      assert_args --ro-bind /dev/null "$PWD/.env"
      refute_mentions "$PWD/missing"

      assert_before "--bind|$PWD|$PWD" "--ro-bind|$PWD|$PWD"
      assert_before "--ro-bind|$PWD|$PWD" "--bind|$PWD/src|$PWD/src"
      assert_before "--tmpfs|$PWD/secrets" "--remount-ro|$PWD/secrets"
    '';
  })

  (mkTest "cwd-access-symlink" {
    jail.extraOptions = c: [ (c.cwd-hide "link/inner") ];
    script = ''
      mkdir -p real/inner
      ln -s real link
      run_jail_fails "is or is inside a symlink"
    '';
  })
]
