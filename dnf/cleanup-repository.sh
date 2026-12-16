#!/usr/bin/env bash

history_before_transaction() {
    local history id
    history=$(dnf5 --noplugins history info last --json) || return 1
    id=$(python3 -c '
import json, sys
data = json.load(sys.stdin)
if not isinstance(data, list) or len(data) > 1:
    sys.exit(1)
if not data:
    print(0)
else:
    value = data[0]["id"]
    if type(value) is not int or value < 1:
        sys.exit(1)
    print(value)
' <<< "$history") || return 1
    printf 'tmp.zoom_history_before=%s\n' "$id"
}

cleanup_repository() (
    local repo_root="$1" before="$2" action="$3" nevra="$4"
    local history target installed version candidate

    [[ "$before" =~ ^[0-9]+$ && ( "$action" == I || "$action" == U ) ]] || return 1
    history=$(dnf5 --noplugins history info last --json) || return 1
    python3 -c '
import json, sys
data = json.load(sys.stdin)
before, action, nevra = sys.argv[1:]
expected = {"I": "Install", "U": "Upgrade"}[action]
if (not isinstance(data, list) or len(data) != 1
        or type(data[0].get("id")) is not int
        or data[0]["id"] <= int(before)
        or data[0].get("status") != "Ok"
        or not any(p.get("nevra") == nevra and p.get("action") == expected
                   for p in data[0].get("packages", []))):
    sys.exit(1)
' "$before" "$action" "$nevra" <<< "$history" || return 1

    [[ -d "$repo_root" && ! -L "$repo_root" ]] || return 1
    exec 9>"$repo_root/.lock" || return 1
    flock -x 9 || return 1
    [[ -L "$repo_root/current" ]] || return 1
    target=$(readlink "$repo_root/current") || return 1
    [[ "$target" =~ ^[.]repository[.][a-zA-Z0-9]{8}$ ]] || return 1
    [[ -d "$repo_root/$target" && ! -L "$repo_root/$target" &&
        -f "$repo_root/$target/.version" && ! -L "$repo_root/$target/.version" ]] || return 1
    version=$(cat "$repo_root/$target/.version") || return 1
    installed=$(rpm -q --qf '%{VERSION}\n' zoom 2>/dev/null) || return 1
    [[ -n "$version" && "$version" == "$installed" ]] || return 1

    for candidate in "$repo_root"/.repository.*; do
        [[ -d "$candidate" && ! -L "$candidate" && "$candidate" != "$repo_root/$target" ]] || continue
        rm -rf -- "$candidate" || return 1
    done
)

run_cleanup_hook() {
    local repo_root="$1"
    shift
    case "${1:-}" in
        pre)
            if [[ "${2:-}" == I || "${2:-}" == U ]]; then
                history_before_transaction || echo "Zoom repository: unable to read transaction history; preserving snapshots" >&2
            fi
            ;;
        post)
            if [[ "${3:-}" == I || "${3:-}" == U ]]; then
                cleanup_repository "$repo_root" "${2#before=}" "$3" "${4:-}" ||
                    echo "Zoom repository: cleanup safety check failed; preserving remaining snapshots" >&2
            fi
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" && "$EUID" -eq 0 ]]; then
    run_cleanup_hook /var/lib/zoom-updater/repository "$@"
fi
