#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_DIR="$ROOT_DIR/dist"
OVERRIDE_VERSION="${1:-${VERSION:-}}"
PACKAGES=(
    "pam-fprintd-clamshell"
    "gdm-fingerprint-unlock-only"
)

STAGING_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

mkdir -p "$DIST_DIR"

built=()

for pkg in "${PACKAGES[@]}"; do
    src="$ROOT_DIR/packages/$pkg"
    stage="$STAGING_DIR/$pkg"

    cp -a "$src" "$stage"

    # Normalize permissions: directories 0755, files 0644, scripts/helpers 0755
    find "$stage" -type d -exec chmod 0755 {} +
    find "$stage" -type f -exec chmod 0644 {} +

    for hook in preinst postinst prerm postrm; do
        if [[ -f "$stage/DEBIAN/$hook" ]]; then
            chmod 0755 "$stage/DEBIAN/$hook"
        fi
    done

    if [[ -d "$stage/usr/libexec" ]]; then
        find "$stage/usr/libexec" -type f -exec chmod 0755 {} +
    fi

    control="$stage/DEBIAN/control"

    if [[ -n "$OVERRIDE_VERSION" ]]; then
        sed -i "s/^Version:.*/Version: $OVERRIDE_VERSION/" "$control"
    fi

    pkg_version="$(awk -F': *' '/^Version:/ { print $2; exit }' "$control")"
    if [[ -z "$pkg_version" ]]; then
        echo "Error: missing Version in $control" >&2
        exit 1
    fi

    if ! grep -q '^Installed-Size:' "$control"; then
        installed_size="$(du -sk --exclude=DEBIAN "$stage" | awk '{ print $1 }')"
        printf 'Installed-Size: %s\n' "$installed_size" >> "$control"
    fi

    rm -f "$DIST_DIR/${pkg}_"*_all.deb
    out_deb="$DIST_DIR/${pkg}_${pkg_version}_all.deb"
    dpkg-deb --root-owner-group --build "$stage" "$out_deb" >/dev/null
    built+=("$out_deb")
done

for deb in "${built[@]}"; do
    echo "$deb"
done
