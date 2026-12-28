#!/usr/bin/env bash
set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly WORK_DIR="${WORK_DIR:-$ROOT_DIR/work}"
readonly OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"
readonly REPO_DIR="${REPO_DIR:-/opt/mbp2011-repo}"
readonly ISO_NAME="${ISO_NAME:-archlinux-mbp2011}"
readonly PROFILE_DIR="$WORK_DIR/profile"

log() {
    printf '[build-iso] %s\n' "$*"
}

die() {
    printf '[build-iso] ERROR: %s\n' "$*" >&2
    exit 1
}

build_mbpfan_repo() {
    local f db_found=0
    for f in "$REPO_DIR"/mbp2011.db*; do
        if [[ -e "$f" ]]; then
            db_found=1
            break
        fi
    done
    if (( db_found )); then
        log "Using existing local repo at $REPO_DIR"
        return 0
    fi

    log "Building mbpfan AUR package into $REPO_DIR..."
    mkdir -p "$REPO_DIR" "$WORK_DIR/aur"

    id -u builder >/dev/null 2>&1 || useradd -m -s /bin/bash builder
    echo 'builder ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/99-mbp2011-builder
    chmod 0440 /etc/sudoers.d/99-mbp2011-builder
    trap 'rm -f /etc/sudoers.d/99-mbp2011-builder' RETURN

    chown -R builder:builder "$WORK_DIR/aur"
    su - builder -c "
        set -euo pipefail
        rm -rf '$WORK_DIR/aur/mbpfan'
        git clone --depth 1 https://aur.archlinux.org/mbpfan.git '$WORK_DIR/aur/mbpfan'
        cd '$WORK_DIR/aur/mbpfan'
        makepkg -s --noconfirm --needed
    "

    cp -v "$WORK_DIR"/aur/mbpfan/*.pkg.tar.* "$REPO_DIR/"
    repo-add "$REPO_DIR/mbp2011.db.tar.gz" "$REPO_DIR"/*.pkg.tar.*
    rm -f /etc/sudoers.d/99-mbp2011-builder
    trap - RETURN
}

prepare_profile() {
    [[ -d /usr/share/archiso/configs/releng ]] || die "archiso releng profile not found (install archiso)"

    rm -rf "$PROFILE_DIR" "$WORK_DIR/iso-work"
    mkdir -p "$PROFILE_DIR" "$OUT_DIR"
    cp -a /usr/share/archiso/configs/releng/. "$PROFILE_DIR/"

    install -d -m 0755 "$PROFILE_DIR/airootfs/usr/local/share/mbp2011"
    install -d -m 0755 "$PROFILE_DIR/airootfs/opt/mbp2011-repo"
    install -d -m 0750 "$PROFILE_DIR/airootfs/root"

    install -m 0755 "$ROOT_DIR/scripts/setup-mbp2011.sh" "$PROFILE_DIR/airootfs/usr/local/share/mbp2011/setup-mbp2011.sh"
    install -m 0755 "$ROOT_DIR/scripts/mac-power-root" "$PROFILE_DIR/airootfs/usr/local/share/mbp2011/mac-power-root"
    install -m 0755 "$ROOT_DIR/scripts/mac-power" "$PROFILE_DIR/airootfs/usr/local/share/mbp2011/mac-power"

    cat >"$PROFILE_DIR/airootfs/root/setup-mbp2011.sh" <<'EOF'
#!/usr/bin/env bash
exec /usr/local/share/mbp2011/setup-mbp2011.sh "$@"
EOF
    chmod 0755 "$PROFILE_DIR/airootfs/root/setup-mbp2011.sh"
    install -m 0644 "$ROOT_DIR/archiso/README-MBP2011.txt" "$PROFILE_DIR/airootfs/root/README-MBP2011.txt"

    cp -a "$REPO_DIR"/. "$PROFILE_DIR/airootfs/opt/mbp2011-repo/"

    local pkg
    for pkg in linux-lts linux-lts-headers dkms broadcom-wl-dkms intel-ucode brightnessctl lm_sensors; do
        if ! grep -qxF "$pkg" "$PROFILE_DIR/packages.x86_64"; then
            printf '%s\n' "$pkg" >>"$PROFILE_DIR/packages.x86_64"
        fi
    done

    sed -i "s/^iso_name=.*/iso_name=\"${ISO_NAME}\"/" "$PROFILE_DIR/profiledef.sh"
    awk '
        {
            print
            if ($0 ~ /^file_permissions=\(/) {
                print "  [\"/root/setup-mbp2011.sh\"]=\"0:0:755\""
                print "  [\"/usr/local/share/mbp2011/setup-mbp2011.sh\"]=\"0:0:755\""
                print "  [\"/usr/local/share/mbp2011/mac-power-root\"]=\"0:0:755\""
                print "  [\"/usr/local/share/mbp2011/mac-power\"]=\"0:0:755\""
            }
        }
    ' "$PROFILE_DIR/profiledef.sh" >"$PROFILE_DIR/profiledef.sh.tmp"
    mv "$PROFILE_DIR/profiledef.sh.tmp" "$PROFILE_DIR/profiledef.sh"
}

main() {
    [[ "$EUID" -eq 0 ]] || die "Run as root"
    build_mbpfan_repo
    prepare_profile

    log "Running mkarchiso..."
    mkarchiso -v -w "$WORK_DIR/iso-work" -o "$OUT_DIR" "$PROFILE_DIR"

    local iso_file
    iso_file="$(find "$OUT_DIR" -maxdepth 1 -type f -name '*.iso' -printf '%T@ %p\n' | sort -nr | head -n 1 | cut -d' ' -f2-)"
    [[ -n "$iso_file" ]] || die "No ISO file produced in $OUT_DIR"

    (
        cd "$OUT_DIR"
        sha256sum "$(basename "$iso_file")" >"$(basename "$iso_file").sha256"
    )
    log "Built ISO: $iso_file"
    log "Checksum: ${iso_file}.sha256"
}

main "$@"
