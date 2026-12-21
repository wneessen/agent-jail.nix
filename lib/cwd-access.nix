{
  lib,
  coreutils,
  name,
}:
combinators:
let
  inherit (combinators) add-runtime defer include-once;
  bin = "${coreutils}/bin";

  normalize =
    combinator: p:
    let
      stripped = lib.removeSuffix "/" (lib.removePrefix "./" p);
      path = if stripped == "" then "." else stripped;
      parts = lib.splitString "/" path;
      valid =
        builtins.isString p
        && !lib.hasPrefix "/" p
        && (path == "." || lib.all (c: c != "" && c != "." && c != "..") parts);
    in
    if valid then
      path
    else
      throw "${name}: ${combinator}: '${toString p}' must be a path inside the working directory, relative to it";

  depth = p: if p == "." then 0 else builtins.length (lib.splitString "/" p);

  runtime =
    entries:
    let
      sorted = lib.sort (a: b: depth a.path < depth b.path) (lib.unique entries);
      paths = map (e: e.path) sorted;
      duplicates = lib.filter (p: lib.count (x: x == p) paths > 1) (lib.unique paths);
    in
    assert lib.assertMsg (duplicates == [ ])
      "${name}: cwd access was set more than once, with different modes, for: ${lib.concatStringsSep ", " duplicates}";
    ''
      cwd_real=$(${bin}/realpath -e "$PWD")
      cwd_remount=()

      cwd_access() {
        local mode=$1 rel=$2 path want real
        if [ "$rel" = . ]; then
          path=$PWD
          want=$cwd_real
        else
          path=$PWD/$rel
          want=$cwd_real/$rel
        fi

        # Missing paths are skipped
        if [ ! -e "$path" ] && [ ! -L "$path" ]; then
          return 0
        fi

        # Refuse symlinks
        real=$(${bin}/realpath -e "$path" 2>/dev/null || true)
        if [ "$real" != "$want" ]; then
          echo "${name}: '$rel' is or is inside a symlink, refusing to start" >&2
          exit 1
        fi

        case $mode in
          readwrite)
            RUNTIME_ARGS+=(--bind "$path" "$path")
            ;;
          readonly)
            RUNTIME_ARGS+=(--ro-bind "$path" "$path")
            ;;
          hide)
            if [ -d "$path" ]; then
              RUNTIME_ARGS+=(--tmpfs "$path")
              cwd_remount+=(--remount-ro "$path")
            else
              RUNTIME_ARGS+=(--ro-bind /dev/null "$path")
            fi
            ;;
        esac
      }

      ${lib.concatMapStrings (e: "cwd_access ${e.mode} ${lib.escapeShellArg e.path}\n") sorted}
      RUNTIME_ARGS+=("''${cwd_remount[@]}")
    '';

  finalize = state: add-runtime (runtime state.cwdAccess) state;

  cwdAccess =
    mode: combinator: path: state:
    include-once "cwd-access" (defer finalize) (
      state
      // {
        cwdAccess = (state.cwdAccess or [ ]) ++ [
          {
            path = normalize combinator path;
            inherit mode;
          }
        ];
      }
    );
in
{
  cwd-readwrite = cwdAccess "readwrite" "cwd-readwrite";
  cwd-readonly = cwdAccess "readonly" "cwd-readonly";
  cwd-hide = cwdAccess "hide" "cwd-hide";
}
