#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
    echo "This test requires root inside a user namespace for RPM's isolated installroot." >&2
    echo "Run: unshare -Ur bash tests/dnf-cleanup-integration-test.sh" >&2
    exit 1
fi

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

for command in dnf5 rpmbuild rpm python3 createrepo_c; do
    command -v "$command" >/dev/null || { echo "Missing $command" >&2; exit 1; }
done
mkdir -p "$tmp_dir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,bin,config/actions.d,root,repos,repository}
chmod 755 "$tmp_dir"
cat > "$tmp_dir/fixture.spec" <<'EOF'
Name: zoom
Version: 999.0
Release: 1
Summary: Disposable Zoom cleanup test fixture
License: MIT
BuildArch: noarch
AutoReqProv: no
%description
Disposable package for DNF cleanup tests.
%install
mkdir -p %{buildroot}/usr/share/zoom-dnf-test
echo test > %{buildroot}/usr/share/zoom-dnf-test/test
%files
/usr/share/zoom-dnf-test/test
EOF
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/fixture.spec" >/dev/null 2>&1
cat > "$tmp_dir/bin/dnf5" <<EOF
#!/usr/bin/env bash
exec /usr/bin/dnf5 --installroot="$tmp_dir/root" --releasever=44 "\$@"
EOF
cat > "$tmp_dir/bin/rpm" <<EOF
#!/usr/bin/env bash
exec /usr/bin/rpm --root "$tmp_dir/root" "\$@"
EOF
cat > "$tmp_dir/hook" <<EOF
#!/usr/bin/env bash
export PATH="$tmp_dir/bin:\$PATH"
source "$repo_dir/dnf/cleanup-repository.sh"
echo "\$*" >> "$tmp_dir/hook-calls"
run_cleanup_hook "$tmp_dir/repository" "\$@"
EOF
chmod +x "$tmp_dir/bin/"* "$tmp_dir/hook"
createrepo_c "$tmp_dir/repos" >/dev/null
cat > "$tmp_dir/repos/test.repo" <<EOF
[test]
name=Disposable repository
baseurl=file://$tmp_dir/repos
enabled=1
gpgcheck=0
EOF
printf '[main]\nname=actions\nenabled=1\n' > "$tmp_dir/config/actions.conf"
grep -E '^(pre|post)_transaction:' "$repo_dir/dnf/zoom-updater.actions" |
    sed "s|enabled=host-only|enabled=installroot-only|; s|/usr/local/libexec/zoom-updater/cleanup-repository|$tmp_dir/hook|" \
    > "$tmp_dir/config/actions.d/test.actions"
mkdir "$tmp_dir/repository/.repository.12345678" "$tmp_dir/repository/.repository.abcdefgh"
echo 999.0 > "$tmp_dir/repository/.repository.12345678/.version"
ln -s .repository.12345678 "$tmp_dir/repository/current"
dnf5 --installroot="$tmp_dir/root" --use-host-config --releasever=44 \
    --setopt="pluginconfpath=$tmp_dir/config" --setopt="plugin_conf_dir=$tmp_dir/config" \
    --setopt="reposdir=$tmp_dir/repos" --nogpgcheck -y \
    install "$tmp_dir/RPMS/noarch/zoom-999.0-1.noarch.rpm" > "$tmp_dir/output" 2>&1 || {
        cat "$tmp_dir/output" >&2
        exit 1
    }
[[ -d "$tmp_dir/repository/.repository.12345678" &&
    ! -e "$tmp_dir/repository/.repository.abcdefgh" ]] || {
        cat "$tmp_dir/output" >&2
        echo "Successful transaction did not clean old snapshots" >&2
        exit 1
    }

mkdir "$tmp_dir/repository/.repository.abcdefgh"
sed 's/^Version: 999.0$/Version: 1000.0/; /^BuildArch:/a Provides: /missing-interpreter
/^%install$/i %pre -p /missing-interpreter\nexit 1' \
    "$tmp_dir/fixture.spec" > "$tmp_dir/failing.spec"
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/failing.spec" >/dev/null 2>&1
if dnf5 --installroot="$tmp_dir/root" --use-host-config --releasever=44 \
    --setopt="pluginconfpath=$tmp_dir/config" --setopt="plugin_conf_dir=$tmp_dir/config" \
    --setopt="reposdir=$tmp_dir/repos" --nogpgcheck -y \
    install "$tmp_dir/RPMS/noarch/zoom-1000.0-1.noarch.rpm" > "$tmp_dir/output" 2>&1; then
    echo "Failing RPM transaction unexpectedly succeeded" >&2
    exit 1
fi
grep -q '^post before=.* U zoom-0:1000.0-1.noarch$' "$tmp_dir/hook-calls" || {
    cat "$tmp_dir/output" >&2
    echo "Failed transaction did not reach the post-transaction hook" >&2
    exit 1
}
[[ -d "$tmp_dir/repository/.repository.12345678" &&
    -d "$tmp_dir/repository/.repository.abcdefgh" ]] || {
        echo "Failed transaction removed a snapshot" >&2
        exit 1
    }
echo "Zoom DNF cleanup integration test passed"
