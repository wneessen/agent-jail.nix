{ jail-nix, llm-agents }:

{
  pkgs,
  agent ? "crush",
  name ? (if builtins.isString agent then "jailed-${agent}" else "jailed-agent"),
  extraPkgs ? [ ],
  allowedDomains ? [ ],
  extraOptions ? (c: [ ]),
  proxyPort ? null,
  extraCaCerts ? [ ],
  useHostCaBundle ? false,
  hideProcSys ? true,
  readOnlyCredentials ? false,
}:
assert proxyPort == null || (builtins.isInt proxyPort && proxyPort > 0 && proxyPort < 65536);
let
  inherit (pkgs) lib;
  system = pkgs.stdenv.hostPlatform.system;
  jail = jail-nix.lib.extend {
    inherit pkgs;
    additionalCombinators = import ./cwd-access.nix {
      inherit lib name;
      inherit (pkgs) coreutils;
    };
  };

  presets = import ../agents {
    agentPkgs = llm-agents.packages.${system};
    inherit (pkgs) coreutils jq;
    inherit readOnlyCredentials;
  };
  profile =
    if builtins.isString agent then
      presets.${agent}
        or (throw "${name}: unknown agent '${agent}', expected one of: ${lib.concatStringsSep ", " (builtins.attrNames presets)}")
    else
      agent;

  commonPkgs = with pkgs; [
    bashInteractive
    curl
    diffutils
    findutils
    gawkInteractive
    git
    gnugrep
    gnutar
    gzip
    jq
    ps
    ripgrep
    unzip
    which
    zsh
  ];

  toRegex = d: "(^|\\.)${lib.escapeRegex d}$";
  filterFile = pkgs.writeText "${name}-allowlist" (
    lib.concatMapStrings (d: toRegex d + "\n") (profile.domains ++ allowedDomains)
  );

  bin = "${pkgs.coreutils}/bin";
  inJailPort = "3128";
  proxyUrl = "http://127.0.0.1:${inJailPort}";

  ## Generate CA bundle for different tools
  cacert =
    if extraCaCerts == [ ] then
      pkgs.cacert
    else
      pkgs.cacert.override { extraCertificateFiles = extraCaCerts; };
  hostCaPath = "/run/agent-ca/ca-bundle.crt";
  caBundle = if useHostCaBundle then hostCaPath else "${cacert}/etc/ssl/certs/ca-bundle.crt";
  nodeCaBundle =
    if useHostCaBundle then hostCaPath else "${cacert}/etc/ssl/certs/ca-no-trust-rules-bundle.crt";
  hostCaRuntime = lib.optionalString useHostCaBundle ''
    RUNTIME_ARGS+=(--ro-bind "$(${bin}/readlink -f /etc/ssl/certs/ca-certificates.crt)" ${hostCaPath})
  '';

  ## We'll choose a random port for the tinyproxy, so we will be able to run
  ## multiple jailed agents at the same time
  choosePort =
    if proxyPort == null then
      ''
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          proxy_port=$(( 20000 + RANDOM % 40000 ))
          start_tinyproxy && break
        done
      ''
    else
      ''
        proxy_port=${toString proxyPort}
        start_tinyproxy || true
      '';

  failMsg =
    if proxyPort == null then
      "${name}: tinyproxy failed to start"
    else
      "${name}: tinyproxy could not bind port ${toString proxyPort} (the port might be already in use. Maybe another ${name} session is already running.)";

  ## We wait .2 seconds for the proxy to start before we perform
  ## a health check.
  startProxy = ''
    proxy_dir=$(${bin}/mktemp -d "''${XDG_RUNTIME_DIR:-/tmp}/${name}.XXXXXX")

    start_tinyproxy() {
      printf '%s\n' \
        "Port $proxy_port" \
        "Listen 127.0.0.1" \
        "Timeout 600" \
        "ConnectPort 443" \
        "FilterType ere" \
        "FilterDefaultDeny Yes" \
        "Filter \"${filterFile}\"" > "$proxy_dir/tinyproxy.conf"
      ${pkgs.tinyproxy}/bin/tinyproxy -d -c "$proxy_dir/tinyproxy.conf" >/dev/null 2>&1 &
      proxy_tp=$!
      ${bin}/sleep 0.2
      kill -0 "$proxy_tp" 2>/dev/null
    }

    ${choosePort}

    if ! kill -0 "$proxy_tp" 2>/dev/null; then
      echo "${failMsg}" >&2
      ${bin}/rm -rf "$proxy_dir"
      exit 1
    fi

    ${pkgs.socat}/bin/socat UNIX-LISTEN:"$proxy_dir/proxy.sock",fork,mode=600 \
      TCP:127.0.0.1:"$proxy_port" >/dev/null 2>&1 &
    proxy_sc=$!
    while [ ! -S "$proxy_dir/proxy.sock" ]; do ${bin}/sleep 0.05; done

    ( while kill -0 $$ 2>/dev/null; do ${bin}/sleep 1; done
      kill "$proxy_tp" "$proxy_sc" 2>/dev/null
      ${bin}/rm -rf "$proxy_dir" ) >/dev/null 2>&1 &

    RUNTIME_ARGS+=(--ro-bind "$proxy_dir/proxy.sock" /run/agent-proxy/proxy.sock)
    ${hostCaRuntime}
  '';

  hideProcSysRuntime = ''
    RUNTIME_ARGS+=(--tmpfs /proc/sys --remount-ro /proc/sys)
  '';
in
jail name profile.package (
  c:
  with c;
  [
    time-zone
    no-new-session
    mount-cwd

    (add-runtime "RUNTIME_ARGS+=(--disable-userns)")

    (add-runtime startProxy)
  ]
  ++ lib.optional hideProcSys (add-runtime hideProcSysRuntime)
  ++ [

    (wrap-entry (entry: ''
      ${pkgs.socat}/bin/socat TCP-LISTEN:${inJailPort},bind=127.0.0.1,fork,reuseaddr \
        UNIX-CONNECT:/run/agent-proxy/proxy.sock &
      ${bin}/sleep 0.1
      ${entry}
    ''))

    (set-env "HTTPS_PROXY" proxyUrl)
    (set-env "https_proxy" proxyUrl)
    (set-env "HTTP_PROXY" proxyUrl)
    (set-env "http_proxy" proxyUrl)
    (set-env "NO_PROXY" "localhost,127.0.0.1")
    (set-env "no_proxy" "localhost,127.0.0.1")
    (set-env "SSL_CERT_FILE" caBundle)
    (set-env "NIX_SSL_CERT_FILE" caBundle)
    (set-env "NODE_EXTRA_CA_CERTS" nodeCaBundle)

    (add-pkg-deps commonPkgs)
    (add-pkg-deps [
      pkgs.socat
      cacert
    ])
    (add-pkg-deps extraPkgs)
  ]
  ++ profile.options c
  ++ extraOptions c
)
