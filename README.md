# Ubuntu Fingerprint Clamshell & Unlock-Only Packages

Two small, independent `Architecture: all` `.deb` packages for Ubuntu systems using `fprintd` and GNOME/GDM:

1. **`pam-fprintd-clamshell`** — Skips fingerprint prompts in PAM (`sudo`, Polkit / Snap / App Center, etc.) whenever the laptop lid is closed in clamshell mode (`systemd-logind` `LidClosed=b true`), falling straight through to password authentication without a timeout. Also skips `pam_fprintd.so` when `common-auth` is invoked by `gdm-password`.
2. **`gdm-fingerprint-unlock-only`** — Wraps `/etc/pam.d/gdm-fingerprint` via `dpkg-divert` so GDM requires a password on initial login after boot/logout (automatically unlocking GNOME Keyring), while continuing to allow fingerprint authentication on the lock screen (`LockedHint=yes`). Also installs a `pam-auth-update` profile that prevents `gdm-password` from invoking `pam_fprintd.so` via `common-auth`, so password login never stalls waiting for a fingerprint timeout.

You can install either package independently or both together. When both are installed, GDM lock-screen fingerprint unlock is also automatically disabled while the laptop lid is closed.

## Building from Source

```bash
./build-debs.sh
```

Optionally pass a version override (otherwise each package uses the `Version:` in its `DEBIAN/control`):

```bash
./build-debs.sh 0.1.0
```

Built packages are written to `dist/`:
- `dist/pam-fprintd-clamshell_<version>_all.deb`
- `dist/gdm-fingerprint-unlock-only_<version>_all.deb`

## Installing

```bash
sudo apt install ./dist/pam-fprintd-clamshell_*.deb ./dist/gdm-fingerprint-unlock-only_*.deb
```

Or install just one:

```bash
sudo apt install ./dist/pam-fprintd-clamshell_*.deb
# or
sudo apt install ./dist/gdm-fingerprint-unlock-only_*.deb
```

> **Safety note:** Whenever changing PAM configuration, keep a virtual console (`Ctrl+Alt+F3`) or separate root shell handy in case you need to inspect logs or remove a package.

## Uninstalling

```bash
sudo apt remove pam-fprintd-clamshell gdm-fingerprint-unlock-only
```

Removing `pam-fprintd-clamshell` restores the `fprintd-no-gdm-password` profile (if `gdm-fingerprint-unlock-only` is still installed) or the stock `fprintd` profile via `pam-auth-update`. Removing `gdm-fingerprint-unlock-only` removes its `dpkg-divert` diversion and restores the original `/etc/pam.d/gdm-fingerprint` file.

## Migrating from Manual Setup

If you previously set up the manual scripts and PAM config snippets before switching to these packages, clean them up first so they do not conflict with the packaged profiles or `dpkg-divert`:

1. Restore `/etc/pam.d/gdm-fingerprint` from your backup:
   ```bash
   sudo mv /etc/pam.d/gdm-fingerprint.bak /etc/pam.d/gdm-fingerprint
   ```
2. Switch back to the stock `fprintd` PAM profile and remove the manual `fprintd-lid` profile:
   ```bash
   sudo pam-auth-update --package --disable fprintd-lid --enable fprintd
   sudo rm -f /usr/share/pam-configs/fprintd-lid
   ```
3. Remove the manual scripts in `/usr/local/bin/`:
   ```bash
   sudo rm -f /usr/local/bin/pam-lid-open /usr/local/bin/pam-gdm-allow-fp
   ```
4. Install the `.deb` packages as shown above.

## Notes on GDM Behavior

`gdm-fingerprint-unlock-only` uses:

```text
auth	requisite	pam_exec.so quiet /usr/libexec/gdm-fingerprint-unlock-only/allow-gdm-fingerprint
```

Instead of failing immediately (which triggers a GNOME Shell `AuthPrompt` soft-reset race that can wipe the pending password callback and stall login until `Esc` is pressed) or spawning `/bin/sleep infinity` (which gets orphaned in its own session under `pam_exec.so` and stays blind if you later open the lid), `allow-gdm-fingerprint` parks itself cleanly:

- It records its parent `gdm-session-worker` PID via `/proc/$$/stat` and exits automatically once `gdm-session-worker` exits after password login, leaving zero orphaned processes.
- On a locked session when the laptop lid is closed (with `pam-fprintd-clamshell` installed), it polls lid state every second and exits `0` as soon as the lid opens—advancing straight to `pam_fprintd.so` so fingerprint unlock works without pressing `Esc`.

## Automatic Upgrade Audit

Both packages install `dpkg` `interest-noawait` file triggers watching:

- `/usr/share/pam-configs/fprintd` (`libpam-fprintd`)
- `/etc/pam.d/gdm-password` (`gdm3`)
- `/usr/lib/os-release` (`base-files`)

Whenever any of those files is updated (including during a release upgrade), `dpkg` runs a read-only audit via `postinst triggered` that:

1. Checks whether stock `pam_fprintd.so` arguments drifted from the packaged profile (`WARNING`).
2. Checks whether `/etc/pam.d/gdm-password` stopped including `common-auth` (`NOTICE` that Ubuntu may have fixed the GNOME 51 `gdm-password` stall).
3. Verifies the packaged PAM profile / `gdm-fingerprint` diversion state.

The audit stays silent on minor upgrades when nothing drifted, prints a one-line `OK` summary on `/usr/lib/os-release` updates, logs notices via `logger`, and always exits `0` so it can never fail an upgrade.

Run it manually anytime or inspect logged upgrade notices:

```bash
/usr/libexec/pam-fprintd-clamshell/audit
/usr/libexec/gdm-fingerprint-unlock-only/audit
journalctl -t pam-fprintd-clamshell -t gdm-fingerprint-unlock-only
```
