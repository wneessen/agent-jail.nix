fail() {
    echo "FAIL: $*" >&2
    if [ -f "$BWRAP_OUT/args" ]; then
        echo "--- bwrap arguments ---" >&2
        cat "$BWRAP_OUT/args" >&2
    fi
    exit 1
}

run_jail() {
    rm -rf "$BWRAP_OUT"
    "$JAIL" "$@" || fail "jail exited with status $?"
    [ -f "$BWRAP_OUT/args" ] || fail "bwrap was not called"
    mapfile -t ARGS <"$BWRAP_OUT/args"
}

run_jail_fails() {
    local expected=$1
    shift
    rm -rf "$BWRAP_OUT"
    if "$JAIL" "$@" 2>"$TMPDIR/stderr"; then
        fail "jail was expected to fail"
    fi
    grep -qF -- "$expected" "$TMPDIR/stderr" ||
        fail "stderr lacks '$expected', got: $(cat "$TMPDIR/stderr")"
    [ ! -e "$BWRAP_OUT/args" ] || fail "bwrap was called although the jail should not start"
}

index_of() {
    local want=("$@") n=$# i j
    for ((i = 0; i + n <= ${#ARGS[@]}; i++)); do
        for ((j = 0; j < n; j++)); do
            [ "${ARGS[i + j]}" = "${want[j]}" ] || continue 2
        done
        echo "$i"
        return 0
    done
    return 1
}

assert_args() {
    index_of "$@" >/dev/null || fail "expected bwrap arguments: $*"
}

refute_args() {
    if index_of "$@" >/dev/null; then
        fail "unexpected bwrap arguments: $*"
    fi
}

refute_mentions() {
    if grep -qF -- "$1" "$BWRAP_OUT/args"; then
        fail "no bwrap argument should mention '$1'"
    fi
}

assert_before() {
    local first second a b
    IFS='|' read -ra first <<<"$1"
    IFS='|' read -ra second <<<"$2"
    a=$(index_of "${first[@]}") || fail "expected bwrap arguments: ${first[*]}"
    b=$(index_of "${second[@]}") || fail "expected bwrap arguments: ${second[*]}"
    [ "$a" -lt "$b" ] || fail "'${first[*]}' should come before '${second[*]}'"
}

arg_after() {
    local i
    i=$(index_of "$@") || fail "expected bwrap arguments: $*"
    echo "${ARGS[i + $#]}"
}

probe() {
    awk -v h="$1" '$1 == h { print $2 }' "$BWRAP_OUT/probes"
}

assert_blocked() {
    local code
    code=$(probe "$1")
    [ "$code" = 403 ] || fail "proxy should block $1 with 403, got '$code'"
}

assert_allowed() {
    local code
    code=$(probe "$1")
    [ -n "$code" ] && [ "$code" != 403 ] || fail "proxy should let $1 through, got '$code'"
}

assert_mode() {
    local mode
    mode=$(stat -c %a "$1")
    [ "$mode" = "$2" ] || fail "$1 should have mode $2, has $mode"
}
