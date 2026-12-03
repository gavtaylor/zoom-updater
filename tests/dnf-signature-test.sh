#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: $0 <signed-zoom-rpm> <zoom-public-key>" >&2
    exit 1
fi
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

export FIXTURE=$(realpath "$1")
key_file=$(realpath "$2")
version=$(rpm -qp --qf '%{VERSION}' "$FIXTURE" 2>/dev/null)
if [[ ! "$version" =~ ^[0-9]+([.][0-9]+)+$ ]]; then
    echo "Unexpected fixture version" >&2
    exit 1
fi
export VERSION="$version"

mkdir -p "$tmp_dir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,bin,valid,invalid,corrupt}
cat > "$tmp_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *client/latest* ]]; then
    echo "https://cdn.zoom.us/prod/$VERSION/zoom_x86_64.rpm"
else
    while [[ "$1" != "-o" ]]; do shift; done
    cp "$FIXTURE" "$2"
fi
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-q" ]]; then
    echo 0.1
else
    /usr/bin/rpm "$@"
fi
EOF
chmod +x "$tmp_dir/bin/"*
export PATH="$tmp_dir/bin:$PATH"
source "$repo_dir/dnf/refresh-repository.sh"
refresh_repository "$tmp_dir/valid" none "$key_file"
[[ -f "$tmp_dir/valid/current/zoom_x86_64.rpm" ]]

head -c 65536 "$FIXTURE" > "$tmp_dir/truncated.rpm"
export FIXTURE="$tmp_dir/truncated.rpm"
if refresh_repository "$tmp_dir/corrupt" none "$key_file"; then
    echo "A truncated RPM was accepted" >&2
    exit 1
fi
[[ ! -e "$tmp_dir/corrupt/current/zoom_x86_64.rpm" ]]

cat > "$tmp_dir/fixture.spec" <<EOF
Name: zoom
Version: $version
Release: 1
Summary: Unsigned Zoom signature test fixture
License: MIT
%description
Disposable unsigned package for signature tests.
%install
mkdir -p %{buildroot}/usr/share/zoom-signature-test
echo test > %{buildroot}/usr/share/zoom-signature-test/test
%files
/usr/share/zoom-signature-test/test
EOF
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/fixture.spec" >/dev/null 2>&1
export FIXTURE="$tmp_dir/RPMS/x86_64/zoom-$version-1.x86_64.rpm"
if refresh_repository "$tmp_dir/invalid" none "$key_file"; then
    echo "An unsigned RPM was accepted" >&2
    exit 1
fi
[[ ! -e "$tmp_dir/invalid/current/zoom_x86_64.rpm" ]]
echo "Zoom RPM signature test passed"
