#!/usr/bin/env bash

refresh_repository() (
    set -o pipefail
    local repo_root="$1" cacheonly="$2" key_file="$3"
    local stage="" link="" installed url version comparison architecture fingerprint signatures package_info
    local expected_fingerprint="84C365D6CC9A4886CA926BCC4F2197399706AC24"
    trap '[[ -z "$stage" ]] || rm -rf -- "$stage"; [[ -z "$link" ]] || rm -f -- "$link"' EXIT

    publish_empty_repository() {
        stage=$(mktemp -d "$repo_root/.repository.XXXXXXXX") || return 1
        chmod 755 "$stage" || return 1
        createrepo_c "$stage" >/dev/null || return 1
        link="$repo_root/.current.$$"
        ln -s "$(basename "$stage")" "$link" || return 1
        mv -Tf "$link" "$repo_root/current" || return 1
        stage="" link=""
    }

    if [[ "$cacheonly" != "none" ]]; then
        return 0
    fi
    mkdir -p "$repo_root" || return 1
    exec 9>"$repo_root/.lock" || return 1
    flock -x 9 || return 1

    if [[ ! -f "$repo_root/current/repodata/repomd.xml" ]]; then
        publish_empty_repository || return 1
    fi
    if ! installed=$(rpm -q --qf '%{VERSION}\n' zoom 2>/dev/null); then
        return 0
    fi
    architecture=$(rpm --eval '%{_host_cpu}') || return 1
    if [[ "$architecture" != "x86_64" ]]; then
        echo "Zoom repository: unsupported architecture $architecture" >&2
        return 1
    fi
    if [[ ! "$installed" =~ ^[0-9A-Za-z._+~-]+$ ]]; then
        echo "Zoom repository: invalid installed RPM version" >&2
        return 1
    fi
    if ! url=$(curl -fsSI --proto '=https' --connect-timeout 10 --max-time 30 \
        https://zoom.us/client/latest/zoom_x86_64.rpm -o /dev/null -w '%{redirect_url}'); then
        echo "Zoom repository: failed to fetch the latest release" >&2
        return 1
    fi
    if [[ "$url" =~ ^https://cdn[.]zoom[.]us/prod/([0-9]+([.][0-9]+)+)/zoom_x86_64[.]rpm$ ]]; then
        version="${BASH_REMATCH[1]}"
    else
        echo "Zoom repository: unexpected release URL" >&2
        return 1
    fi
    comparison=$(rpm --eval "%{lua: print(rpm.vercmp('$installed', '$version'))}") || return 1
    if [[ "$comparison" != "-1" ]]; then
        if [[ -f "$repo_root/current/.version" ]] &&
            [[ $(cat "$repo_root/current/.version") != "$version" ]]; then
            publish_empty_repository || return 1
        fi
        return 0
    fi

    mkdir -p -m 700 "$repo_root/.gnupg" || return 1
    fingerprint=$(gpg --batch --no-options --homedir "$repo_root/.gnupg" \
        --show-keys --with-colons "$key_file" |
        awk -F: '$1 == "pub" { count++; primary=1; next }
            $1 == "fpr" && primary { print $10; primary=0 }
            END { if (count != 1) exit 1 }') || {
        echo "Zoom repository: unable to inspect signing key" >&2
        return 1
    }
    if [[ "$fingerprint" != "$expected_fingerprint" ]]; then
        echo "Zoom repository: unexpected signing key fingerprint" >&2
        return 1
    fi
    if [[ -f "$repo_root/current/.version" ]] &&
        [[ $(cat "$repo_root/current/.version") == "$version" ]]; then
        return 0
    fi

    echo "Zoom repository: downloading release $version before the DNF transaction" >&2
    stage=$(mktemp -d "$repo_root/.repository.XXXXXXXX") || return 1
    if ! curl -fsS --proto '=https' --connect-timeout 10 --max-time 1800 \
        "$url" -o "$stage/zoom_x86_64.rpm"; then
        echo "Zoom repository: RPM download failed" >&2
        return 1
    fi
    mkdir "$stage/.rpmdb" || return 1
    if ! rpmkeys --dbpath "$stage/.rpmdb" --import "$key_file"; then
        echo "Zoom repository: failed to import signing key into isolated keyring" >&2
        return 1
    fi
    if ! signatures=$(rpmkeys --dbpath "$stage/.rpmdb" --checksig --verbose \
        "$stage/zoom_x86_64.rpm" 2>&1) ||
        ! grep -qiE 'signature.*: OK' <<< "$signatures"; then
        echo "Zoom repository: RPM signature verification failed" >&2
        return 1
    fi
    package_info=$(rpm --dbpath "$stage/.rpmdb" -qp --qf '%{NAME}\n%{VERSION}\n%{ARCH}\n' \
        "$stage/zoom_x86_64.rpm") || return 1
    if [[ "$package_info" != "$(printf 'zoom\n%s\nx86_64' "$version")" ]]; then
        echo "Zoom repository: unexpected RPM identity" >&2
        return 1
    fi
    rm -rf -- "$stage/.rpmdb" || return 1
    chmod 755 "$stage" || return 1
    chmod 644 "$stage/zoom_x86_64.rpm" || return 1
    printf '%s\n' "$version" > "$stage/.version" || return 1
    createrepo_c "$stage" >/dev/null || return 1
    link="$repo_root/.current.$$"
    ln -s "$(basename "$stage")" "$link" || return 1
    mv -Tf "$link" "$repo_root/current" || return 1
    stage="" link=""
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    if [[ "$EUID" -eq 0 && "${2:-}" == "zoom-local.enabled=1" ]]; then
        refresh_repository /var/lib/zoom-updater/repository "${1:-none}" \
            /etc/pki/rpm-gpg/RPM-GPG-KEY-zoom-updater
    fi
fi
