# zoom-updater

A small standalone script that checks for and installs the latest
[Zoom](https://zoom.us/download) desktop client release on Linux.

## Why this exists

Zoom does not ship a dnf/apt repo or an in-app updater for the Linux build,
so updates have to be downloaded and installed by hand. This script fills
that gap: it checks the latest version Zoom is currently serving, compares
it to what's installed, and installs the update if one is available.

## Requirements

- `curl`
- One of:
  - `dnf` or `yum` + `rpm` (Fedora, RHEL, openSUSE, etc.)
  - `apt-get` + `dpkg` (Debian, Ubuntu, etc.)
- `sudo` access to install packages

## Installation

Clone this repo, or download the script directly:

```bash
curl -fsSL https://raw.githubusercontent.com/gavtaylor/zoom-updater/main/update-zoom.sh -o ~/.local/bin/update-zoom
chmod +x ~/.local/bin/update-zoom
```

Make sure `~/.local/bin` is on your `PATH`. Then run it whenever you want to check for updates:

```bash
update-zoom
```

### Using it as a shell function instead

If you'd rather source it as a bash function (e.g. from your `.bashrc` or a
`bashrc.d/` snippet), download the script somewhere permanent and source it:

```bash
curl -fsSL https://raw.githubusercontent.com/gavtaylor/zoom-updater/main/update-zoom.sh -o ~/.bashrc.d/update-zoom.sh
```

```bash
# in .bashrc
for f in ~/.bashrc.d/*.sh; do source "$f"; done
```

The script detects whether it's being run directly or sourced, and only
auto-executes when run directly, so sourcing it just makes the
`update-zoom` function available in your shell without running it.

### Integrate with DNF5

The DNF5 Actions plugin maintains a local repository, allowing Zoom updates
to appear in DNF's normal transaction. From a trusted local clone, install
the prerequisites and download Zoom's signing key:

```bash
sudo dnf install libdnf5-plugin-actions createrepo_c gnupg2 curl python3
curl -fsS --proto '=https' https://zoom.us/linux/download/pubkey -o zoom-signing-key.asc
gpg --show-keys --fingerprint zoom-signing-key.asc
```

Verify that the primary fingerprint is
`84C3 65D6 CC9A 4886 CA92 6BCC 4F21 9739 9706 AC24`, then install:

```bash
sudo install -d -m 755 /usr/local/libexec/zoom-updater /etc/dnf/libdnf5-plugins/actions.d
sudo install -m 644 zoom-signing-key.asc /etc/pki/rpm-gpg/RPM-GPG-KEY-zoom-updater
sudo install -m 755 dnf/refresh-repository.sh /usr/local/libexec/zoom-updater/refresh-repository
sudo install -m 755 dnf/cleanup-repository.sh /usr/local/libexec/zoom-updater/cleanup-repository
sudo install -m 644 dnf/zoom-local.repo /etc/yum.repos.d/zoom-local.repo
sudo install -m 644 dnf/zoom-updater.actions /etc/dnf/libdnf5-plugins/actions.d/zoom-updater.actions
rm zoom-signing-key.asc
```

The hook checks the installed version against Zoom's latest-release redirect
before downloading anything. When a newer version is available, the RPM is
downloaded **before** DNF asks for confirmation, verified against the pinned
Zoom signing key in an isolated keyring, and cached. DNF also checks the RPM's
signature during installation; it may prompt to import Zoom's key. If Zoom
rotates its signing key, update the pinned fingerprint before accepting it.

The hook runs as root when the repository is enabled; unprivileged queries use
the last prepared repository. Cache-only operations do not contact Zoom. If
Zoom is not installed, the hook does not install it. Failed refreshes are
reported without blocking unrelated DNF operations, and the previous
repository remains available. After a successful Zoom install or upgrade, the
cleanup hook removes all non-current repository snapshots under
`/var/lib/zoom-updater/repository`. It holds the refresh lock and preserves the
current snapshot; if the transaction history cannot confirm success or the
current version does not match the installed RPM, snapshots are retained.

Keep the scripts, signing key, repository configuration and repository
directory root-owned, and update them only from a trusted checkout. To disable
the integration, remove both the `.actions` file and `zoom-local.repo`. The
manual script remains available separately.

## What it does

1. Reads the currently installed version (`rpm -q` or `dpkg-query`).
2. Zoom doesn't publish a version API or release feed. Its "latest" download
   link (`zoom.us/client/latest/...`) 302-redirects to a CDN URL that embeds
   the version number, so the script sends a `HEAD` request and reads that
   redirect to learn the latest version without downloading the ~300MB
   package.
3. If already up to date, exits with no changes.
4. If an update is available, prompts for `sudo` up front (before the
   download, not after), downloads the correct package for your package
   manager, and installs it.
5. Verifies the installed version actually matches the expected version
   after install, this catches package managers reporting a false "success"
   on a no-op transaction.
6. Warns (without blocking) if the Zoom process is still running, since
   closing the window only minimises it to the tray on most desktop
   environments. It needs to be fully quit and relaunched to pick up the new
   version.

## Known limitations

- **Manual script: no explicit signature verification.** Zoom signs its RPM
  package, but the standalone script delegates package verification to the
  system package manager and its configuration.
- Only supports `x86_64`/`amd64` builds. Open an issue/PR if you need `arm64`
  support.
- Relies on the current `zoom.us/client/latest/...` → CDN redirect
  behaviour to detect versions. If Zoom changes this scheme, version
  detection will start failing loudly (rather than silently installing the
  wrong thing) and the script will need a small update.

## Related projects

Sibling script for another Linux app Microsoft doesn't provide a package
manager or in-app update path for:
[github-copilot-updater](https://github.com/gavtaylor/github-copilot-updater).

## Contributing

This is intentionally kept small and dependency-light. PRs welcome for genuine
bug fixes or missing distro support, please avoid scope creep into a general
Zoom config manager, that's a different project.

Run the cleanup integration test in a user namespace so RPM can change into
its temporary installroot without requiring host root privileges:

```bash
unshare -Ur bash tests/dnf-cleanup-integration-test.sh
```

This requires enabled unprivileged user namespaces and the DNF5 Actions plugin,
`rpmbuild`, `rpm`, `python3`, and `createrepo_c`.

## License

MIT, see [LICENSE](LICENSE).
