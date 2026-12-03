#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

for command in dnf rpmbuild createrepo_c gpg rpmkeys; do
    command -v "$command" >/dev/null || { echo "Missing $command" >&2; exit 1; }
done
if rpm -q zoom >/dev/null 2>&1; then
    :
else
    echo "This test requires an installed zoom RPM" >&2
    exit 1
fi

mkdir -p "$tmp_dir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,bin,config/actions.d,repos,repository}
chmod 755 "$tmp_dir"
cat > "$tmp_dir/fixture.spec" <<'EOF'
Name: zoom
Version: 999.0
Release: 1
Summary: Disposable Zoom repository test fixture
License: MIT
%description
Disposable package for DNF repository tests.
%install
mkdir -p %{buildroot}/usr/share/zoom-dnf-test
echo test > %{buildroot}/usr/share/zoom-dnf-test/test
%files
/usr/share/zoom-dnf-test/test
EOF
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/fixture.spec" >/dev/null 2>&1
fixture="$tmp_dir/RPMS/x86_64/zoom-999.0-1.x86_64.rpm"
touch "$tmp_dir/key"
cat > "$tmp_dir/bin/curl" <<EOF
#!/usr/bin/env bash
echo request >> "$tmp_dir/requests"
if [[ "\$*" == *client/latest* ]]; then
    echo "https://cdn.zoom.us/prod/999.0/zoom_x86_64.rpm"
else
    while [[ "\$1" != "-o" ]]; do shift; done
    cp "$fixture" "\$2"
fi
EOF
cat > "$tmp_dir/bin/gpg" <<'EOF'
#!/usr/bin/env bash
printf 'pub:::::::::\nfpr:::::::::84C365D6CC9A4886CA926BCC4F2197399706AC24:\n'
EOF
# Signature verification against a real RPM is covered separately.
cat > "$tmp_dir/bin/rpmkeys" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *--checksig* ]]; then
    echo 'Header OpenPGP signature: OK'
fi
EOF
chmod +x "$tmp_dir/bin/"*
cat > "$tmp_dir/refresh" <<EOF
#!/usr/bin/env bash
export PATH="$tmp_dir/bin:\$PATH"
source "$repo_dir/dnf/refresh-repository.sh"
if [[ "\${2:-}" == "zoom-local.enabled=1" ]]; then
    refresh_repository "$tmp_dir/repository" "\$1" "$tmp_dir/key"
fi
EOF
chmod +x "$tmp_dir/refresh"
printf '[main]\nname=actions\nenabled=1\n' > "$tmp_dir/config/actions.conf"
printf '%s\n' "repos_configured::::$tmp_dir/refresh \${conf.cacheonly} \${conf.zoom-local.enabled}" > "$tmp_dir/config/actions.d/test.actions"
cat > "$tmp_dir/repos/zoom.repo" <<EOF
[zoom-local]
name=Disposable Zoom repository
baseurl=file://$tmp_dir/repository/current
enabled=1
metadata_expire=0
gpgcheck=1
EOF
options=(--setopt="pluginconfpath=$tmp_dir/config"
    --setopt="plugin_conf_dir=$tmp_dir/config" --setopt="reposdir=$tmp_dir/repos")
if dnf "${options[@]}" --assumeno upgrade zoom > "$tmp_dir/output" 2>&1; then
    echo "The disposable upgrade unexpectedly proceeded" >&2
    exit 1
fi
if ! grep -q 'zoom.*999.0-1.*zoom-local' "$tmp_dir/output"; then
    cat "$tmp_dir/output" >&2
    exit 1
fi
[[ $(wc -l < "$tmp_dir/requests") == 2 ]]
dnf "${options[@]}" --cacheonly repolist >/dev/null
dnf "${options[@]}" --disablerepo='*' repolist >/dev/null
[[ $(wc -l < "$tmp_dir/requests") == 2 ]]
echo "Zoom DNF integration test passed"
