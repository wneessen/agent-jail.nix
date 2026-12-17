{
  description = "Python project with jailed agent";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    agent-jail = {
      url = "github:wneessen/agent-jail.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      flake-utils,
      agent-jail,
      ...
    }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (
      system:
      let
        pkgs = import nixpkgs { inherit system; };

        pythonEnv = pkgs.python3.withPackages (
          python-pkgs: with python-pkgs; [
            ## add your additionally required python pkgs here
            ## e. g.
            # requests
          ]
        );
      in
      {
        devShells.default = pkgs.mkShell {
          packages = [
            pkgs.nixd
            (agent-jail.lib.mkJailedAgent {
              inherit pkgs;
              agent = "crush";
              extraPkgs = [ pythonEnv ];
              allowedDomains = [
                # your domains
              ];
              extraOptions = c: [
                # (c.try-fwd-env "SOME_ENV")
              ];
            })
          ];
        };
      }
    );
}
