{
  description = "Go project with jailed agent";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    go-overlay = {
      url = "github:purpleclay/go-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };
    agent-jail = {
      url = "github:wneessen/agent-jail.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      flake-utils,
      go-overlay,
      agent-jail,
      ...
    }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (
      system:
      let
        pkgs = import nixpkgs {
          inherit system;
          overlays = [ go-overlay.overlays.default ];
        };
        go = pkgs.go-bin.latestStable;
      in
      {
        devShells.default = pkgs.mkShell {
          packages = [
            pkgs.nixd
            (agent-jail.lib.mkJailedAgent {
              inherit pkgs;
              agent = "crush";
              extraPkgs = [
                go
                go.tools.gofumpt.latest
                go.tools.golangci-lint.latest
              ];
              allowedDomains = [
                "proxy.golang.org"
                "sum.golang.org"
                "github.com"
              ];
              extraOptions =
                c: with c; [
                  (set-env "GOTOOLCHAIN" "local")
                  (try-readwrite (noescape "~/go"))
                  (try-readwrite (noescape "~/.cache/go-build"))
                ];
            })
          ];
        };
      }
    );
}
