#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/sbin:/usr/bin:/sbin:/bin"

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LOCAL_REPO_DIR="/opt/mbp2011-repo"
readonly PACMAN_CONF="/etc/pacman.conf"
readonly REPO_MARKER_BEGIN="# >>> MBP2011 TEMP REPO BEGIN >>>"
readonly REPO_MARKER_END="# <<< MBP2011 TEMP REPO END <<<"
readonly TLP_CONF="/etc/tlp.d/10-macbook-power.conf"

WITH_XFCE=0
TARGET_USER=""
IN_CHROOT=0
REPO_ADDED=0

log() {
    printf '[mbp2011] %s\n' "$*"
}

warn() {
    printf '[mbp2011] WARNING: %s\n' "$*" >&2
}

die() {
    printf '[mbp2011] ERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: setup-mbp2011.sh [--with-xfce] [--user <username>]
EOF
    exit 1
}

parse_args() {
    while (( $# > 0 )); do
        case "$1" in
            --with-xfce)
                WITH_XFCE=1
                shift
                ;;
            --user)
                [[ -n "${2:-}" ]] || die "Missing username after --user"
                TARGET_USER="$2"
                shift 2
                ;;
            -h|--help)
                usage
                ;;
            *)
                die "Unknown argument: $1"
                ;;
        esac
    done
}

detect_chroot() {
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        if systemd-detect-virt --chroot >/dev/null 2>&1; then
            IN_CHROOT=1
            return 0
        fi
    fi
    if [[ -r /proc/1/root ]] && [[ "$(stat -c %d:%i / 2>/dev/null || echo a)" != "$(stat -c %d:%i /proc/1/root 2>/dev/null || echo b)" ]]; then
        IN_CHROOT=1
    fi
}

detect_target_user() {
    if [[ -n "$TARGET_USER" ]]; then
        id "$TARGET_USER" >/dev/null 2>&1 || die "User '$TARGET_USER' does not exist"
        return 0
    fi
    if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]] && id "$SUDO_USER" >/dev/null 2>&1; then
        TARGET_USER="$SUDO_USER"
        return 0
    fi
    TARGET_USER="$(awk -F: '$3 >= 1000 && $1 != "nobody" { print $1; exit }' /etc/passwd)"
    [[ -n "$TARGET_USER" ]] || warn "No regular user (UID >= 1000) found; specify --user <name> later"
}

remove_temp_repo() {
    if [[ -f "$PACMAN_CONF" ]] && grep -qF "$REPO_MARKER_BEGIN" "$PACMAN_CONF"; then
        local tmp
        tmp="$(mktemp /tmp/pacman.conf.XXXXXX)"
        awk -v b="$REPO_MARKER_BEGIN" -v e="$REPO_MARKER_END" '
            $0 == b { skip = 1; next }
            $0 == e { skip = 0; next }
            !skip { print }
        ' "$PACMAN_CONF" >"$tmp"
        chmod 0644 "$tmp"
        mv "$tmp" "$PACMAN_CONF"
        log "Removed temporary [mbp2011] repository from $PACMAN_CONF"
    fi
    REPO_ADDED=0
}

cleanup() {
    if (( REPO_ADDED )); then
        remove_temp_repo
    fi
}
trap cleanup EXIT

enable_multilib() {
    if grep -qE '^\[multilib\]$' "$PACMAN_CONF"; then
        return 0
    fi
    if grep -qE '^#\[multilib\]$' "$PACMAN_CONF"; then
        local tmp
        tmp="$(mktemp /tmp/pacman.conf.XXXXXX)"
        awk '
            /^#\[multilib\]$/ { print "[multilib]"; want_inc = 1; next }
            want_inc && /^#Include = \/etc\/pacman\.d\/mirrorlist$/ {
                print "Include = /etc/pacman.d/mirrorlist"
                want_inc = 0
                next
            }
            { print }
        ' "$PACMAN_CONF" >"$tmp"
        chmod 0644 "$tmp"
        mv "$tmp" "$PACMAN_CONF"
        log "Enabled [multilib] in $PACMAN_CONF"
    else
        warn "[multilib] section not found in $PACMAN_CONF; lib32-* packages may fail"
    fi
}

add_temp_repo() {
    local db_found=0
    local f
    for f in "$LOCAL_REPO_DIR"/mbp2011.db*; do
        if [[ -e "$f" ]]; then
            db_found=1
            break
        fi
    done

    if (( ! db_found )); then
        warn "Local repo $LOCAL_REPO_DIR with mbp2011.db not found; mbpfan will only be installed if already available"
        return 1
    fi

    remove_temp_repo
    cat >>"$PACMAN_CONF" <<EOF
$REPO_MARKER_BEGIN
[mbp2011]
SigLevel = Optional TrustAll
Server = file://$LOCAL_REPO_DIR
$REPO_MARKER_END
EOF
    REPO_ADDED=1
    log "Temporarily added [mbp2011] repository ($LOCAL_REPO_DIR)"
    return 0
}

has_desktop_environment() {
    local pkg
    for pkg in xfce4 plasma-desktop gnome-shell lxqt mate cinnamon budgie-desktop sway hyprland i3-wm; do
        if pacman -Qq "$pkg" >/dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

install_packages() {
    local has_local_repo=0
    enable_multilib
    if add_temp_repo; then
        has_local_repo=1
    fi

    log "Updating system packages..."
    pacman -Syu --noconfirm

    local -a pkgs=(
        linux-lts linux-lts-headers dkms broadcom-wl-dkms intel-ucode
        mesa lib32-mesa mesa-utils libva-intel-driver libva-utils
        gamemode lib32-gamemode wine winetricks lib32-libpulse
        tlp intel-gpu-tools lm_sensors powertop brightnessctl
        zram-generator ananicy-cpp
    )

    if (( WITH_XFCE )) || ! has_desktop_environment; then
        log "Adding Xfce desktop, audio, Cyrillic fonts, and networking packages..."
        pkgs+=(
            xorg-server xfce4 xfce4-goodies lightdm lightdm-gtk-greeter
            xf86-input-libinput networkmanager wpa_supplicant network-manager-applet
            pipewire pipewire-pulse pipewire-alsa wireplumber
            noto-fonts ttf-dejavu xdg-user-dirs gvfs
        )
    fi

    if (( has_local_repo )) || pacman -Si mbpfan >/dev/null 2>&1; then
        pkgs+=(mbpfan)
    else
        warn "mbpfan not found in active repositories; install it later from AUR or /opt/mbp2011-repo"
    fi

    log "Installing packages..."
    pacman -S --needed --noconfirm "${pkgs[@]}"

    if pacman -Qq pipewire-pulse >/dev/null 2>&1; then
        pacman -S --needed --noconfirm lib32-pipewire
    fi

    remove_temp_repo
}

verify_dkms() {
    local pkgbase_file kver status
    if ! command -v dkms >/dev/null 2>&1; then
        warn "dkms command not found"
        return 0
    fi

    log "Checking broadcom-wl-dkms status..."
    status="$(dkms status || true)"
    printf '%s\n' "$status"

    for pkgbase_file in /usr/lib/modules/*/pkgbase; do
        [[ -r "$pkgbase_file" ]] || continue
        if [[ "$(<"$pkgbase_file")" == "linux-lts" ]]; then
            kver="$(basename "$(dirname "$pkgbase_file")")"
            if ! grep -qE "broadcom-wl/.*${kver}.*installed" <<<"$status"; then
                log "Running dkms autoinstall -k $kver..."
                dkms autoinstall -k "$kver"
            fi
        fi
    done
}

configure_user_and_de_services() {
    if [[ -n "$TARGET_USER" ]]; then
        log "Adding $TARGET_USER to groups: gamemode, video"
        getent group gamemode >/dev/null 2>&1 || groupadd -r gamemode
        getent group video >/dev/null 2>&1 || groupadd -r video
        usermod -aG gamemode,video "$TARGET_USER"
    fi

    if (( WITH_XFCE )); then
        enable_unit lightdm.service
        enable_unit NetworkManager.service
    fi
}

enable_unit() {
    local unit="$1"
    if ! systemctl list-unit-files "$unit" >/dev/null 2>&1; then
        warn "Unit $unit not found, skipping enable"
        return 0
    fi
    if (( IN_CHROOT )); then
        systemctl enable "$unit"
    else
        systemctl enable --now "$unit" || systemctl enable "$unit"
    fi
}

mask_unit_if_exists() {
    local unit="$1"
    if systemctl list-unit-files "$unit" >/dev/null 2>&1; then
        if (( ! IN_CHROOT )); then
            systemctl disable --now "$unit" >/dev/null 2>&1 || true
        else
            systemctl disable "$unit" >/dev/null 2>&1 || true
        fi
        systemctl mask "$unit" >/dev/null 2>&1 || true
        log "Disabled and masked $unit"
    fi
}

configure_cooling_and_modules() {
    mkdir -p /etc/modules-load.d /etc/modprobe.d

    cat >/etc/modules-load.d/mbpfan.conf <<'EOF'
coretemp
applesmc
EOF

    cat >/etc/mbpfan.conf <<'EOF'
[general]
low_temp = 55
high_temp = 64
max_temp = 75
polling_interval = 1
EOF

    cat >/etc/modprobe.d/i915.conf <<'EOF'
options i915 enable_fbc=1
EOF

    cat >/etc/modprobe.d/disable-unused-mac.conf <<'EOF'
blacklist firewire_ohci
blacklist firewire_core
blacklist thunderbolt
# blacklist sdhci_pci
EOF

    enable_unit mbpfan.service
}

append_cmdline_tokens_unique() {
    local current="$1"
    shift
    local tok
    for tok in "$@"; do
        if [[ ! " $current " =~ [[:space:]]${tok}[[:space:]] ]]; then
            current="${current:+$current }$tok"
        fi
    done
    printf '%s\n' "$current"
}

configure_bootloader() {
    local -a wanted_params=("acpi_backlight=native" "mitigations=off")
    local grub_default="/etc/default/grub"
    local grub_cfg="/boot/grub/grub.cfg"
    local found_bootloader=0

    if [[ -f "$grub_default" ]] && command -v grub-mkconfig >/dev/null 2>&1; then
        found_bootloader=1
        log "Detected GRUB bootloader"

        local line quote cur updated tmp
        tmp="$(mktemp /tmp/grub.XXXXXX)"
        if grep -qE '^GRUB_CMDLINE_LINUX_DEFAULT=' "$grub_default"; then
            line="$(grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "$grub_default" | head -n 1)"
            quote='"'
            cur="${line#GRUB_CMDLINE_LINUX_DEFAULT=}"
            cur="${cur#\"}"; cur="${cur%\"}"
            cur="${cur#\'}"; cur="${cur%\'}"
            updated="$(append_cmdline_tokens_unique "$cur" "${wanted_params[@]}")"
            awk -v val="GRUB_CMDLINE_LINUX_DEFAULT=${quote}${updated}${quote}" '
                !done && /^GRUB_CMDLINE_LINUX_DEFAULT=/ { print val; done = 1; next }
                { print }
            ' "$grub_default" >"$tmp"
            chmod 0644 "$tmp"
            mv "$tmp" "$grub_default"
        else
            rm -f "$tmp"
            updated="$(append_cmdline_tokens_unique "" "${wanted_params[@]}")"
            printf 'GRUB_CMDLINE_LINUX_DEFAULT="%s"\n' "$updated" >>"$grub_default"
        fi

        mkdir -p "$(dirname "$grub_cfg")"
        grub-mkconfig -o "$grub_cfg"

        if [[ -f /boot/intel-ucode.img ]] && grep -q 'intel-ucode\.img' "$grub_cfg"; then
            log "Verified intel-ucode.img is included in $grub_cfg"
        else
            warn "intel-ucode.img was NOT verified in $grub_cfg (check intel-ucode package and /boot mount)"
        fi
    else
        local entries_dir="" entry cur updated tmp
        for entries_dir in /boot/loader/entries /efi/loader/entries /boot/efi/loader/entries; do
            [[ -d "$entries_dir" ]] || continue
            for entry in "$entries_dir"/*.conf; do
                [[ -f "$entry" ]] || continue
                found_bootloader=1
                log "Updating systemd-boot entry: $entry"
                tmp="$(mktemp /tmp/sdboot.XXXXXX)"
                if grep -qE '^options[[:space:]]+' "$entry"; then
                    cur="$(awk '/^options[[:space:]]+/ { sub(/^options[[:space:]]+/, ""); print; exit }' "$entry")"
                    updated="$(append_cmdline_tokens_unique "$cur" "${wanted_params[@]}")"
                    awk -v opt="options $updated" '
                        !done && /^options[[:space:]]+/ { print opt; done = 1; next }
                        { print }
                    ' "$entry" >"$tmp"
                else
                    cat "$entry" >"$tmp"
                    updated="$(append_cmdline_tokens_unique "" "${wanted_params[@]}")"
                    printf 'options %s\n' "$updated" >>"$tmp"
                fi
                chmod 0644 "$tmp"
                mv "$tmp" "$entry"

                if ! grep -q 'intel-ucode\.img' "$entry"; then
                    warn "Entry $entry does not reference intel-ucode.img"
                fi
            done
        done
    fi

    if (( ! found_bootloader )); then
        warn "Neither GRUB nor systemd-boot configuration found; add 'acpi_backlight=native mitigations=off' manually"
    fi

    warn "SECURITY NOTICE: 'mitigations=off' disables hardware CPU side-channel mitigations (Spectre/Meltdown)."
}

set_env_kv() {
    local file="$1" key="$2" val="$3"
    touch "$file"
    if grep -qE "^${key}=" "$file"; then
        local tmp
        tmp="$(mktemp /tmp/env.XXXXXX)"
        awk -v k="$key" -v v="$val" '
            BEGIN { done = 0 }
            $0 ~ "^" k "=" { if (!done) { print k "=" v; done = 1 } next }
            { print }
        ' "$file" >"$tmp"
        chmod 0644 "$tmp"
        mv "$tmp" "$file"
    else
        printf '%s=%s\n' "$key" "$val" >>"$file"
    fi
}

configure_env_memory_ssd_input() {
    set_env_kv /etc/environment "MESA_DISK_CACHE_SINGLE_FILE" "1"
    set_env_kv /etc/environment "MESA_SHADER_CACHE_MAX_SIZE" "8G"

    mkdir -p /etc/systemd /etc/sysctl.d /etc/udev/rules.d /etc/systemd/journald.conf.d /etc/X11/xorg.conf.d

    cat >/etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
EOF

    cat >/etc/sysctl.d/99-mbp2011-perf.conf <<'EOF'
vm.swappiness=180
vm.watermark_boost_factor=0
vm.watermark_scale_factor=125
vm.page-cluster=0
vm.max_map_count=1048576
EOF

    cat >/etc/udev/rules.d/60-ssd-scheduler.rules <<'EOF'
ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="0", ATTR{queue/scheduler}="mq-deadline"
EOF

    cat >/etc/systemd/journald.conf.d/00-size.conf <<'EOF'
[Journal]
SystemMaxUse=50M
EOF

    cat >/etc/X11/xorg.conf.d/00-keyboard.conf <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "us,ru"
    Option "XkbOptions" "grp:alt_shift_toggle"
EndSection
EOF

    cat >/etc/X11/xorg.conf.d/30-touchpad.conf <<'EOF'
Section "InputClass"
    Identifier "libinput-touchpad"
    MatchIsTouchpad "on"
    Driver "libinput"
    Option "Tapping" "on"
    Option "NaturalScrolling" "on"
    Option "ClickMethod" "clickfinger"
EndSection
EOF

    enable_unit fstrim.timer
    enable_unit ananicy-cpp.service
    enable_unit systemd-oomd.service
}

read_intel_gpu_freqs() {
    local card rpn rp0
    for card in /sys/class/drm/card[0-9]*; do
        [[ -d "$card" ]] || continue
        if [[ -r "$card/gt_RPn_freq_mhz" && -r "$card/gt_RP0_freq_mhz" ]]; then
            rpn="$(<"$card/gt_RPn_freq_mhz")"
            rp0="$(<"$card/gt_RP0_freq_mhz")"
            if [[ "$rpn" =~ ^[0-9]+$ && "$rp0" =~ ^[0-9]+$ ]] && (( rpn > 0 && rp0 >= rpn )); then
                printf '%s %s 1\n' "$rpn" "$rp0"
                return 0
            fi
        fi
    done
    printf '650 1150 0\n'
}

configure_tlp() {
    mask_unit_if_exists power-profiles-daemon.service
    mask_unit_if_exists systemd-rfkill.service
    mask_unit_if_exists systemd-rfkill.socket

    local gpu_info gpu_min gpu_max gpu_real
    gpu_info="$(read_intel_gpu_freqs)"
    read -r gpu_min gpu_max gpu_real <<<"$gpu_info"
    if (( ! gpu_real )); then
        warn "Using fallback HD 3000 GPU clocks (${gpu_min}/${gpu_max} MHz). Run 'mac-power calibrate-gpu' on the MacBook Pro 2011."
    else
        log "Detected Intel GPU clocks: min=${gpu_min} MHz, max=${gpu_max} MHz"
    fi

    local s_prf="_ON_AC" s_bal="_ON_BAT" s_sav="_ON_SAV"
    if grep -qs '_ON_PRF' /usr/share/tlp/defaults.conf /etc/tlp.conf; then
        s_prf="_ON_PRF"
        s_bal="_ON_BAL"
        s_sav="_ON_SAV"
    fi
    log "Using TLP profile suffixes: $s_prf / $s_bal / $s_sav"

    mkdir -p /etc/tlp.d
    cat >"$TLP_CONF" <<EOF
CPU_DRIVER_OPMODE${s_prf}=passive
CPU_DRIVER_OPMODE${s_bal}=passive
CPU_DRIVER_OPMODE${s_sav}=passive

CPU_SCALING_GOVERNOR${s_prf}=performance
CPU_SCALING_GOVERNOR${s_bal}=schedutil
CPU_SCALING_GOVERNOR${s_sav}=schedutil

CPU_ENERGY_PERF_POLICY${s_prf}=performance
CPU_ENERGY_PERF_POLICY${s_bal}=balance_power
CPU_ENERGY_PERF_POLICY${s_sav}=power

CPU_MIN_PERF${s_prf}=0
CPU_MIN_PERF${s_bal}=0
CPU_MIN_PERF${s_sav}=0

CPU_MAX_PERF${s_prf}=100
CPU_MAX_PERF${s_bal}=80
CPU_MAX_PERF${s_sav}=60

CPU_BOOST${s_prf}=1
CPU_BOOST${s_bal}=1
CPU_BOOST${s_sav}=0

INTEL_GPU_MIN_FREQ${s_prf}=${gpu_max}
INTEL_GPU_MAX_FREQ${s_prf}=${gpu_max}
INTEL_GPU_BOOST_FREQ${s_prf}=${gpu_max}

INTEL_GPU_MIN_FREQ${s_bal}=0
INTEL_GPU_MAX_FREQ${s_bal}=0
INTEL_GPU_BOOST_FREQ${s_bal}=0

INTEL_GPU_MIN_FREQ${s_sav}=${gpu_min}
INTEL_GPU_MAX_FREQ${s_sav}=${gpu_min}
INTEL_GPU_BOOST_FREQ${s_sav}=${gpu_min}

SATA_LINKPWR${s_prf}=max_performance
SATA_LINKPWR${s_bal}=med_power_with_dipm
SATA_LINKPWR${s_sav}=med_power_with_dipm

PCIE_ASPM_ON_SAV=powersupersave

RUNTIME_PM${s_prf}=on
RUNTIME_PM${s_bal}=auto
RUNTIME_PM${s_sav}=auto

AHCI_RUNTIME_PM${s_prf}=on
AHCI_RUNTIME_PM${s_bal}=auto
AHCI_RUNTIME_PM${s_sav}=auto

BAY_POWEROFF_ON_SAV=1
SOUND_POWER_SAVE_ON_SAV=1
WIFI_PWR_ON_SAV=on
USB_AUTOSUSPEND=1
NMI_WATCHDOG=0
MAX_LOST_WORK_SECS_ON_SAV=60
EOF

    enable_unit tlp.service
}

install_mac_power() {
    local src_root="${SCRIPT_DIR}/mac-power-root"
    local src_user="${SCRIPT_DIR}/mac-power"

    [[ -f "$src_root" ]] || die "Missing $src_root"
    [[ -f "$src_user" ]] || die "Missing $src_user"

    install -d -m 0755 /usr/local/libexec /usr/local/bin /etc/sudoers.d
    install -o root -g root -m 0755 "$src_root" /usr/local/libexec/mac-power-root
    install -o root -g root -m 0755 "$src_user" /usr/local/bin/mac-power

    if [[ -n "$TARGET_USER" ]]; then
        local tmp_sudo
        tmp_sudo="$(mktemp /tmp/mac-power.sudoers.XXXXXX)"
        printf '%s ALL=(root) NOPASSWD: /usr/local/libexec/mac-power-root\n' "$TARGET_USER" >"$tmp_sudo"
        if ! visudo -cf "$tmp_sudo"; then
            rm -f "$tmp_sudo"
            die "visudo validation failed for /etc/sudoers.d/mac-power"
        fi
        install -o root -g root -m 0440 "$tmp_sudo" /etc/sudoers.d/mac-power
        rm -f "$tmp_sudo"
        log "Installed validated /etc/sudoers.d/mac-power for $TARGET_USER"
    else
        warn "Skipped /etc/sudoers.d/mac-power because no target user was found"
    fi
}

main() {
    [[ "$EUID" -eq 0 ]] || die "Run as root"
    parse_args "$@"
    detect_chroot
    detect_target_user

    log "Starting MacBook Pro 2011 setup (user=${TARGET_USER:-none}, with_xfce=${WITH_XFCE}, chroot=${IN_CHROOT})"
    install_packages
    verify_dkms
    configure_user_and_de_services
    configure_cooling_and_modules
    configure_bootloader
    configure_env_memory_ssd_input
    configure_tlp
    install_mac_power
    log "Setup completed successfully."
}

main "$@"
