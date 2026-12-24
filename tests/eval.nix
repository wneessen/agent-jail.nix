{
  pkgs,
  mkJailedAgent,
  testMkJailedAgent,
}:
let
  inherit (pkgs) lib;

  agent = {
    package = pkgs.hello;
    domains = [ ];
    options = _: [ ];
  };

  mk = args: testMkJailedAgent ({ inherit pkgs agent; } // args);
  evaluates = drv: (builtins.tryEval drv.drvPath).success;
  withOptions = f: mk { extraOptions = f; };

  accepts = expr: {
    inherit expr;
    expected = true;
  };
  rejects = expr: {
    inherit expr;
    expected = false;
  };

  cases =
    name: check: values:
    map (v: lib.nameValuePair "test ${name} ${builtins.toJSON v}" (check v)) values;

  cwdPath = p: evaluates (withOptions (c: [ (c.cwd-readonly p) ]));
  proxyPort =
    p:
    evaluates (mk {
      proxyPort = p;
    });
  preset =
    a:
    evaluates (mk {
      agent = a;
    });

  tests =
    lib.listToAttrs (
      cases "cwd-access accepts" (p: accepts (cwdPath p)) [
        "."
        "./"
        "src"
        "./src"
        "src/"
        "a/b/c"
      ]
      ++ cases "cwd-access rejects" (p: rejects (cwdPath p)) [
        "../x"
        "./../x"
        "/etc"
        "a/../b"
        "a/./b"
        "a//b"
      ]
      ++ cases "proxyPort accepts" (p: accepts (proxyPort p)) [
        null
        1
        8080
        65535
      ]
      ++ cases "proxyPort rejects" (p: rejects (proxyPort p)) [
        0
        (-1)
        65536
        "8080"
      ]
      ++ cases "agent preset accepts" (a: accepts (preset a)) [
        "claude"
        "crush"
      ]
      ++ cases "agent preset rejects" (a: rejects (preset a)) [
        "unknown"
      ]
    )
    // {
      "test cwd-access rejects one path with two modes" = rejects (
        evaluates (
          withOptions (c: [
            (c.cwd-readonly "src")
            (c.cwd-hide "./src/")
          ])
        )
      );
      "test cwd-access allows repeating the same mode" = accepts (
        evaluates (
          withOptions (c: [
            (c.cwd-readonly "src")
            (c.cwd-readonly "src")
          ])
        )
      );
      "test default name for a preset" = {
        expr = (mk { agent = "claude"; }).name;
        expected = "jailed-claude";
      };
      "test default name for a custom profile" = {
        expr = (mk { }).name;
        expected = "jailed-agent";
      };
      "test custom name" = {
        expr = (mk { name = "my-jail"; }).name;
        expected = "my-jail";
      };

      "test real claude preset evaluates" = accepts (
        evaluates (mkJailedAgent {
          inherit pkgs;
          agent = "claude";
        })
      );
      "test real crush preset evaluates" = accepts (
        evaluates (mkJailedAgent {
          inherit pkgs;
          agent = "crush";
        })
      );
    };

  failures = lib.debug.runTests tests;
in
pkgs.runCommand "agent-jail-eval-tests"
  {
    failures = lib.concatMapStringsSep "\n" (
      f: "  ${f.name}: expected ${builtins.toJSON f.expected}, got ${builtins.toJSON f.result}"
    ) failures;
    passed = toString (builtins.length (builtins.attrNames tests));
  }
  (
    if failures == [ ] then
      ''
        echo "$passed eval tests passed"
        touch $out
      ''
    else
      ''
        echo "eval tests failed:"
        echo "$failures"
        exit 1
      ''
  )
