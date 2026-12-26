# AGENTS.md

## Repository Overview

This repository builds two independent `Architecture: all` Debian packages (`.deb`) for Ubuntu systems using `fprintd` and GNOME/GDM:

- `packages/pam-fprintd-clamshell/` — installs `pam-auth-update` profile `fprintd-clamshell` and `/usr/libexec/pam-fprintd-clamshell/allow-fprintd` so `pam_fprintd.so` is skipped in `common-auth` when the laptop lid is closed (`systemd-logind` `LidClosed=b true`) or when `$PAM_SERVICE` is `gdm-password`.
- `packages/gdm-fingerprint-unlock-only/` — diverts `/etc/pam.d/gdm-fingerprint` to `/etc/pam.d/gdm-fingerprint.distrib` so GDM only allows fingerprint auth when the user already has a locked session (`LockedHint=yes`), plus installs `fprintd-no-gdm-password` and `/usr/libexec/gdm-fingerprint-unlock-only/skip-gdm-password` so `gdm-password` never claims the fingerprint reader through `common-auth`.
- `build-debs.sh` — stages and builds both packages into `dist/` (gitignored).
- `.github/workflows/release.yml` — builds and verifies both `.deb`s on `ubuntu-latest` and attaches `dist/*.deb` to GitHub Releases on `v*` tags.

## Host Safety

- Never modify host `/etc/pam.d/`, `/usr/share/pam-configs/`, or `/usr/local/bin/`, and never run `apt install`, `dpkg -i`, or `pam-auth-update` against the host system unless the user explicitly asks you to.

## Build & Verification Commands

Run from the repository root (`/home/lihengcao/Developer/agy`):

```bash
# Build both .deb packages (optional version override; no sudo/fakeroot needed)
./build-debs.sh [version]

# Syntax-check build script, maintainer scripts, and PAM helpers
bash -n build-debs.sh
for f in packages/*/DEBIAN/preinst packages/*/DEBIAN/postinst packages/*/DEBIAN/prerm packages/*/DEBIAN/postrm packages/*/usr/libexec/*/*; do sh -n "$f"; done

# Verify literal tab indentation in pam-auth-update profiles
grep -P '^\t' packages/*/usr/share/pam-configs/*

# Inspect built .deb metadata, permissions, and packaged files
dpkg-deb --info dist/pam-fprintd-clamshell_*.deb
dpkg-deb --contents dist/pam-fprintd-clamshell_*.deb
dpkg-deb --info dist/gdm-fingerprint-unlock-only_*.deb
dpkg-deb --contents dist/gdm-fingerprint-unlock-only_*.deb
dpkg-deb --fsys-tarfile dist/gdm-fingerprint-unlock-only_*.deb | tar -xOf - ./etc/pam.d/gdm-fingerprint
```

Note: `build-debs.sh` uses `dpkg-deb --root-owner-group --build` and automatically sets `Installed-Size` and normalized permissions (`0755` for directories, `DEBIAN/{preinst,postinst,prerm,postrm}`, and `usr/libexec/*/*`; `0644` for other files).

## Critical PAM & Packaging Invariants

1. **Literal tabs in `pam-configs`:** Lines under `Auth:` and `Auth-Initial:` in `packages/*/usr/share/pam-configs/*` must begin with a literal tab (`\t`), not spaces, or `pam-auth-update` will fail to parse them.
2. **Keep `pam_exec.so` paired with `pam_fprintd.so`:** In both `fprintd-clamshell` and `fprintd-no-gdm-password`, keep `[success=ignore default=1] pam_exec.so ...` directly before `pam_fprintd.so` inside the same `pam-configs` profile so `default=1` can never accidentally skip `pam_unix.so`.
3. **`/var/lib/pam/auth` format:** `pam-auth-update` records enabled profiles in `/var/lib/pam/auth` as `Module: <profile-name>` (not bare `<profile-name>`). Maintainer scripts check `grep -qx 'Module: ...' /var/lib/pam/auth`.
4. **Profile priorities & conflicts:** `fprintd-clamshell` (`Priority: 262`) > `fprintd-no-gdm-password` (`Priority: 261`) > stock `fprintd` (`Priority: 260`). `Conflicts:` references profile filenames (`fprintd fprint ...`).
5. **Skip `gdm-password` in `common-auth`:** Ubuntu's `/etc/pam.d/gdm-password` includes `@include common-auth`. Both `common-auth` profiles must exit `1` when `PAM_SERVICE=gdm-password`; otherwise, whenever `gdm-fingerprint` blocks, `gdm-password` claims the sensor itself and stalls login until `pam_fprintd`'s timeout expires.
6. **Park rejected `gdm-fingerprint` workers inside `allow-gdm-fingerprint` (never fail immediately or use `/bin/sleep infinity`):** `packages/gdm-fingerprint-unlock-only/etc/pam.d/gdm-fingerprint` uses:
   ```text
   auth	requisite	pam_exec.so quiet /usr/libexec/gdm-fingerprint-unlock-only/allow-gdm-fingerprint
   ```
   and `allow-gdm-fingerprint` itself waits while its parent `gdm-session-worker` PID is alive (checked via `/proc/$$/stat`):
   - Do **not** return `exit 1` (`PAM_AUTH_ERR`) immediately while `gdm-session-worker` is still running: failing `gdm-fingerprint` emits `conversation-stopped` → `AuthPrompt` soft-reset, which races with `gdm-password` prompting and can wipe `AuthPrompt._pendingCallback`, stalling password submission until `Esc` is pressed.
   - Do **not** park with `/bin/sleep infinity`: `pam_exec.so` starts children in a new session (`setsid`), so GDM killing `gdm-session-worker` leaves `/bin/sleep infinity` orphaned under PID 1, and it never wakes up if the user opens the lid after waking in clamshell mode. Watching PPID and `LidClosed` inside `allow-gdm-fingerprint` fixes both.
7. **`dpkg-divert` without `DEBIAN/conffiles`:** `gdm-fingerprint-unlock-only` diverts `/etc/pam.d/gdm-fingerprint` to `/etc/pam.d/gdm-fingerprint.distrib` in `preinst` and removes the diversion in `postrm`. Do **not** list `/etc/pam.d/gdm-fingerprint` in `DEBIAN/conffiles`, or `apt remove` leaves the shim behind and `dpkg-divert --remove --rename` fails.
8. **POSIX `sh` & `systemd-logind`:** Keep all `DEBIAN/*` maintainer scripts and `usr/libexec/*/*` helpers strict POSIX `#!/bin/sh` (no bashisms). Query lid and session lock state via `busctl` / `loginctl` rather than `/proc/acpi/button/lid/*/state`.
9. **Non-blocking `dpkg` audit triggers:** Both packages define `DEBIAN/triggers` with `interest-noawait` on `/usr/share/pam-configs/fprintd`, `/etc/pam.d/gdm-password`, and `/usr/lib/os-release`, handled in `postinst triggered` via `usr/libexec/<pkg>/audit`. Keep `audit` strictly read-only and always exiting `0` so it can never block or break `apt` / `do-release-upgrade`.

## Release Workflow

- Do not commit `dist/` or `build/` (listed in `.gitignore`).
- Update `Version:` in `packages/*/DEBIAN/control` (or pass a version to `./build-debs.sh`, which tag pushes `v*` in `.github/workflows/release.yml` do automatically after stripping the leading `v`).
