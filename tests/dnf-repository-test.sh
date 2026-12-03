#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

mkdir "$tmp_dir/bin" "$tmp_dir/repository"
cat > "$tmp_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *client/latest* ]]; then
    cat "$REDIRECT_FILE"
else
    while [[ "$1" != "-o" ]]; do shift; done
    cp "$RPM_FIXTURE" "$2"
    echo download >> "$DOWNLOADS"
fi
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    -q) cat "$INSTALLED_VERSION" ;;
    --dbpath) printf 'zoom\n2.0\nx86_64\n' ;;
    --eval)
        if [[ "$2" == '%{_host_cpu}' ]]; then
            echo x86_64
        else
            echo "$COMPARISON"
        fi
        ;;
esac
EOF
cat > "$tmp_dir/bin/gpg" <<'EOF'
#!/usr/bin/env bash
printf 'pub:::::::::\nfpr:::::::::%s:\n' "$KEY_FINGERPRINT"
EOF
cat > "$tmp_dir/bin/rpmkeys" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *--checksig* ]]; then
    if [[ "$SIGNATURE_VALID" == 1 ]]; then
        echo 'Header OpenPGP signature: OK'
    else
        echo 'Payload SHA256 digest: OK'
    fi
fi
EOF
cat > "$tmp_dir/bin/createrepo_c" <<'EOF'
#!/usr/bin/env bash
mkdir -p "$1/repodata"
echo metadata > "$1/repodata/repomd.xml"
EOF
chmod +x "$tmp_dir/bin/"*
export PATH="$tmp_dir/bin:$PATH"
export REDIRECT_FILE="$tmp_dir/redirect" RPM_FIXTURE="$tmp_dir/package.rpm"
export INSTALLED_VERSION="$tmp_dir/installed" DOWNLOADS="$tmp_dir/downloads"
export KEY_FINGERPRINT=84C365D6CC9A4886CA926BCC4F2197399706AC24 SIGNATURE_VALID=1
echo 'test package' > "$RPM_FIXTURE"
echo 'https://cdn.zoom.us/prod/2.0/zoom_x86_64.rpm' > "$REDIRECT_FILE"
touch "$tmp_dir/zoom.pub"

source "$repo_dir/dnf/refresh-repository.sh"

echo 2.0 > "$INSTALLED_VERSION"
export COMPARISON=0
refresh_repository "$tmp_dir/repository" none "$tmp_dir/zoom.pub"
[[ -f "$tmp_dir/repository/current/repodata/repomd.xml" ]]
[[ ! -e "$DOWNLOADS" ]]

echo 1.0 > "$INSTALLED_VERSION"
export COMPARISON=-1
refresh_repository "$tmp_dir/repository" none "$tmp_dir/zoom.pub"
[[ $(wc -l < "$DOWNLOADS") == 1 ]]
[[ -f "$tmp_dir/repository/current/zoom_x86_64.rpm" ]]
refresh_repository "$tmp_dir/repository" none "$tmp_dir/zoom.pub"
[[ $(wc -l < "$DOWNLOADS") == 1 ]]

old_target=$(readlink "$tmp_dir/repository/current")
echo 'https://evil.example/prod/3.0/zoom_x86_64.rpm' > "$REDIRECT_FILE"
if refresh_repository "$tmp_dir/repository" none "$tmp_dir/zoom.pub"; then
    echo "An untrusted download URL was accepted" >&2
    exit 1
fi
[[ $(readlink "$tmp_dir/repository/current") == "$old_target" ]]

echo 'https://cdn.zoom.us/prod/3.0/zoom_x86_64.rpm' > "$REDIRECT_FILE"
export SIGNATURE_VALID=0
if refresh_repository "$tmp_dir/repository" none "$tmp_dir/zoom.pub"; then
    echo "An unsigned RPM was accepted" >&2
    exit 1
fi
[[ $(readlink "$tmp_dir/repository/current") == "$old_target" ]]

export SIGNATURE_VALID=1 KEY_FINGERPRINT=0000000000000000000000000000000000000000
if refresh_repository "$tmp_dir/repository" none "$tmp_dir/zoom.pub"; then
    echo "An unexpected key was accepted" >&2
    exit 1
fi
[[ $(readlink "$tmp_dir/repository/current") == "$old_target" ]]
rm "$REDIRECT_FILE"
refresh_repository "$tmp_dir/repository" all "$tmp_dir/zoom.pub"
echo "Zoom DNF repository tests passed"
