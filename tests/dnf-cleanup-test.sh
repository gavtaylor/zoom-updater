#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

mkdir "$tmp_dir/bin" "$tmp_dir/repository"
cat > "$tmp_dir/bin/dnf5" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == '--noplugins history info last --json' ]] || exit 1
cat "$HISTORY"
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
cat "$INSTALLED_VERSION"
EOF
chmod +x "$tmp_dir/bin/"*
export PATH="$tmp_dir/bin:$PATH" HISTORY="$tmp_dir/history" INSTALLED_VERSION="$tmp_dir/installed"
root="$tmp_dir/repository"
nevra='zoom-0:2.0-1.x86_64'
source "$repo_dir/dnf/cleanup-repository.sh"

make_snapshots() {
    mkdir -p "$root/.repository.12345678" "$root/.repository.abcdefgh" "$root/.repository.87654321"
    printf '2.0\n' > "$root/.repository.12345678/.version"
    ln -sfn .repository.12345678 "$root/current"
}
history() {
    printf '[{"id":%s,"status":"%s","packages":[{"nevra":"%s","action":"%s"}]}]\n' \
        "$1" "$2" "$3" "$4" > "$HISTORY"
}
assert_preserved() {
    [[ -d "$root/.repository.12345678" && -d "$root/.repository.abcdefgh" &&
        -d "$root/.repository.87654321" ]]
}

make_snapshots
echo 2.0 > "$INSTALLED_VERSION"
history 10 Ok "$nevra" Upgrade
[[ $(history_before_transaction) == 'tmp.zoom_history_before=10' ]]
echo '[]' > "$HISTORY"
[[ $(history_before_transaction) == 'tmp.zoom_history_before=0' ]]

history 11 Error "$nevra" Upgrade
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
history 10 Ok "$nevra" Upgrade
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
history 11 Ok 'zoom-0:1.0-1.x86_64' Upgrade
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
history 11 Ok "$nevra" Install
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
history 11 Ok "$nevra" Upgrade
if cleanup_repository "$root" 10 R "$nevra"; then exit 1; fi
assert_preserved
echo 'not json' > "$HISTORY"
if cleanup_repository "$root" 10 U "$nevra" 2>/dev/null; then exit 1; fi
assert_preserved
history 11 Ok "$nevra" Upgrade
echo 1.0 > "$INSTALLED_VERSION"
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
echo 2.0 > "$INSTALLED_VERSION"
rm "$root/.repository.12345678/.version"
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
echo 2.0 > "$root/.repository.12345678/.version"
ln -sfn /tmp "$root/current"
if cleanup_repository "$root" 10 U "$nevra"; then exit 1; fi
assert_preserved
ln -sfn .repository.12345678 "$root/current"

cleanup_repository "$root" 10 U "$nevra"
[[ -d "$root/.repository.12345678" && ! -e "$root/.repository.abcdefgh" &&
    ! -e "$root/.repository.87654321" ]]
make_snapshots
history 12 Ok "$nevra" Install
cleanup_repository "$root" 11 I "$nevra"
[[ -d "$root/.repository.12345678" && ! -e "$root/.repository.abcdefgh" ]]

make_snapshots
ln -s .repository.12345678 "$root/.repository.symlink"
exec 8>"$root/.lock"
flock -x 8
cleanup_repository "$root" 11 I "$nevra" &
cleanup_pid=$!
sleep 0.2
kill -0 "$cleanup_pid"
assert_preserved
flock -u 8
wait "$cleanup_pid"
[[ ! -e "$root/.repository.abcdefgh" && -L "$root/.repository.symlink" ]]
echo "Zoom DNF cleanup tests passed"
