#!/bin/sh
# install.sh - installer for the RTL8852CU (0bda:c832) USB Wi-Fi driver on QNAP QTS
# https://github.com/kokojacket/qnap-rtl8852cu-wifi
#
# Run ON THE NAS, as admin, from the repository root:   sh install.sh <command> [options]
#
#   check        Compatibility report, read-only. KEY=VALUE lines, last line VERDICT=<...>.
#                Exit 0 = COMPATIBLE, 2 = ABI_MATCH, 1 = anything else.
#   install [--dir DIR] [--accept-abi-match]
#                Copy module + loader to DIR (default: <default volume>/rtl8852cu-wifi), load the
#                driver, register wlan0 with QTS. Refuses unless check says COMPATIBLE; on
#                ABI_MATCH only with --accept-abi-match (ask the user first).
#   autoload enable [--dir DIR] [--allow-autorun-setting]
#                Add a boot hook to autorun.sh on the config partition. If the QTS setting
#                Misc/Autorun is off it is only switched on with --allow-autorun-setting.
#   autoload disable
#                Remove the boot hook.
#   status [--dir DIR]
#                What is installed / loaded / registered / hooked, read-only.
#   uninstall [--dir DIR] [--unload] [--purge]
#                Remove the boot hook and the QTS registration. --unload also rmmods the driver
#                (untested; rebooting is the safer way). --purge deletes DIR.
#
# Environment:
#   DRYRUN=1        print what would change instead of changing it (install, autoload, uninstall)
#   AUTORUN_FILE=F  edit file F instead of autorun.sh on the config partition (for testing)

set -u

REPO=$(cd "$(dirname "$0")" && pwd)
KO_SRC=$REPO/module/8852cu.ko
MD5_FILE=$REPO/module/8852cu.ko.md5
LOADER_SRC=$REPO/nas-scripts/load-8852cu.sh

# The kernel the prebuilt module was built and verified on (TS-464C2, QTS 5.2.4.3079 build 20250321).
EXPECT_REL='5.10.60-qnap'
EXPECT_VER='#1 SMP Fri Mar 21 01:07:02 CST 2025'
EXPECT_PLATFORM='X86_JASPERLAKE'
EXPECT_ARCH='x86_64'
# md5 of stock QTS modules on that kernel. If a different QTS build ships byte-identical copies,
# its kernel config and the headers these modules depend on (net, wireless, USB) are unchanged.
ABI_REF='cfg80211.ko=b7f0160ff63ee76e96f4e653d14a1225
mac80211.ko=44e593f5f8d2428419c99a84a20e73e3
usbnet.ko=bc4172aa286edb1b5727d5c87d892f89
mt76-usb.ko=00095b504a2591ea6024c1fd035cd149
8021q.ko=714fe13afdcfbe064b71d57dd625c3a1'

USB_VID=0bda
USB_PID=c832
USB_PID_CDROM=1a2b

MARK_BEGIN='# >>> qnap-rtl8852cu-wifi >>>'
MARK_END='# <<< qnap-rtl8852cu-wifi <<<'
QSH=/usr/local/sbin/qsh
WPA_CLI=/usr/local/bin/wpa_cli
WATCH_PID=/var/run/rtl8852cu-band-watch.pid   # the loader's 5 GHz watcher (PREFER_5G)
DRYRUN=${DRYRUN:-}

die() { echo "ERROR: $*" >&2; echo "RESULT=FAILED"; exit 1; }
run() { if [ -n "$DRYRUN" ]; then echo "DRYRUN: $*"; else "$@"; fi; }

usb_present() {
    for d in /sys/bus/usb/devices/*; do
        [ "$(cat "$d/idVendor" 2>/dev/null)" = "$USB_VID" ] && [ "$(cat "$d/idProduct" 2>/dev/null)" = "$1" ] && return 0
    done
    return 1
}
usb_list() {
    for d in /sys/bus/usb/devices/*; do
        [ -f "$d/idVendor" ] || continue
        [ "$(cat "$d/bDeviceClass" 2>/dev/null)" = 09 ] && continue   # hubs
        echo "$(cat "$d/idVendor"):$(cat "$d/idProduct") $(cat "$d/product" 2>/dev/null)"
    done
}
adapter_dir() {
    for d in /sys/bus/usb/devices/*; do
        [ "$(cat "$d/idVendor" 2>/dev/null)" = "$USB_VID" ] && [ "$(cat "$d/idProduct" 2>/dev/null)" = "$USB_PID" ] && { echo "$d"; return 0; }
    done
    return 1
}
# USB link of the adapter, with a note on what the loader does about it
adapter_usb() {
    d=$(adapter_dir) || return 1
    sp=$(cat "$d/speed" 2>/dev/null)
    case "$sp" in
        5000|10000|20000) echo "${sp}M (USB 3)" ;;
        *)  if module_loaded; then echo "${sp}M (USB 2; driver loaded without switching to USB 3, or USB 3 did not come up)"
            elif [ -e "$d/port/peer" ]; then echo "${sp}M (USB 2 for now, as every adapter starts; the port has a USB 3 half, so loading switches it to USB 3)"
            else echo "${sp}M (USB 2; no USB 3 half found for this port, it stays USB 2)"
            fi ;;
    esac
}
watch_pid() { p=$(cat $WATCH_PID 2>/dev/null) && grep -q band-watch "/proc/$p/cmdline" 2>/dev/null && echo "$p"; }
# band, channel and width of the current Wi-Fi link, from the driver
wifi_band() {
    awk -F'[=,() ]+' '/^cur_channel=/ {ch = $2; bw = $5}
        END {if (ch != "") printf "%s GHz, channel %s, %s\n", (ch > 14 ? "5" : "2.4"), ch, bw}' \
        /proc/net/rtl8852cu/wlan0/ap_info 2>/dev/null
}
platform() { awk -F' = ' '/^Platform =/ {print $2; exit}' /etc/platform.conf 2>/dev/null; }
defvol() { /sbin/getcfg SHARE_DEF defVolMP -f /etc/config/def_share.info 2>/dev/null; }
default_dir() { v=$(defvol); [ -n "$v" ] && echo "$v/rtl8852cu-wifi"; }
is_root() { [ "$(id -u)" = 0 ]; }
module_loaded() { /sbin/lsmod 2>/dev/null | grep -q '^8852cu '; }
# wlan0 has a "device_type = wlan" section in QTS's NetworkService config
registered() {
    awk '/^\[/ {if (w && d) f = 1; w = 0; d = 0}
         /^ifname = wlan0$/ {w = 1}
         /^device_type = wlan$/ {d = 1}
         END {if (w && d) f = 1; exit !f}' /etc/config/nm.conf 2>/dev/null
}
# prints the modules whose md5 differs from ABI_REF; empty output = all identical
abi_diff() {
    md=/lib/modules/$(uname -r)
    echo "$ABI_REF" | while IFS='=' read -r m sum; do
        have=$(md5sum "$md/$m" 2>/dev/null | awk '{print $1}')
        [ "$have" = "$sum" ] || echo "$m"
    done
}
check_dir() {
    case "$1" in
        /share/?*) ;;
        *) die "install dir must be under /share/ (the QTS root filesystem is a RAM disk): $1" ;;
    esac
    case "$1" in *[!A-Za-z0-9._/-]*) die "install dir may only contain letters, digits and . _ / -: $1" ;; esac
}

# ---------------------------------------------------------------- check
cmd_check() {
    verdict=""
    set_verdict() { [ -n "$verdict" ] || verdict=$1; }

    if [ -x /sbin/getcfg ] && [ -f /etc/platform.conf ]; then echo "QNAP_QTS=yes"; else echo "QNAP_QTS=no"; set_verdict NOT_QNAP; fi
    if is_root; then echo "IS_ROOT=yes"; else echo "IS_ROOT=no"; fi
    echo "QTS_VERSION=$(/sbin/getcfg System Version 2>/dev/null) build $(/sbin/getcfg System 'Build Number' 2>/dev/null)"
    echo "MODEL=$(/sbin/getcfg System Model 2>/dev/null)"
    echo "ARCH=$(uname -m)"
    echo "PLATFORM=$(platform)"
    echo "KERNEL_RELEASE=$(uname -r)"
    echo "KERNEL_VERSION=$(uname -v)"
    echo "VERIFIED_ON=$EXPECT_ARCH $EXPECT_PLATFORM $EXPECT_REL $EXPECT_VER"

    md5_expect=$(awk '{print $1}' "$MD5_FILE" 2>/dev/null)
    md5_have=$(md5sum "$KO_SRC" 2>/dev/null | awk '{print $1}')
    if [ -n "$md5_expect" ] && [ "$md5_expect" = "$md5_have" ] && [ -f "$LOADER_SRC" ]; then
        echo "REPO_FILES=ok"
    else
        echo "REPO_FILES=missing_or_corrupt (module md5 '$md5_have', expected '$md5_expect')"; set_verdict REPO_INCOMPLETE
    fi

    kernel=mismatch
    if [ "$(uname -m)" = "$EXPECT_ARCH" ] && [ "$(uname -r)" = "$EXPECT_REL" ]; then
        diff=$(abi_diff)
        if [ -z "$diff" ]; then echo "ABI_FINGERPRINT=identical"; else echo "ABI_FINGERPRINT=differs:" $diff; fi
        if [ "$(uname -v)" = "$EXPECT_VER" ] && [ "$(platform)" = "$EXPECT_PLATFORM" ]; then
            kernel=exact
        elif [ -z "$diff" ]; then
            kernel=abi_match
        fi
    else
        echo "ABI_FINGERPRINT=not_checked (kernel release or arch differs)"
    fi
    echo "KERNEL=$kernel"
    [ $kernel = mismatch ] && set_verdict KERNEL_MISMATCH

    missing=""
    [ -f "/lib/modules/$(uname -r)/cfg80211.ko" ] || /sbin/lsmod 2>/dev/null | grep -q '^cfg80211 ' || missing="$missing cfg80211"
    [ -x "$QSH" ] || missing="$missing qsh"
    [ -x /sbin/hal_dev_pos ] || missing="$missing hal_dev_pos"
    if [ -z "$missing" ]; then echo "QTS_COMPONENTS=ok"; else echo "QTS_COMPONENTS=missing:$missing"; set_verdict QTS_MISSING_COMPONENTS; fi

    if usb_present $USB_PID; then
        echo "ADAPTER=present ($USB_VID:$USB_PID)"
        echo "ADAPTER_USB=$(adapter_usb)"
    elif usb_present $USB_PID_CDROM; then
        echo "ADAPTER=cdrom_mode ($USB_VID:$USB_PID_CDROM)"; set_verdict ADAPTER_IN_CDROM_MODE
    else
        echo "ADAPTER=absent"; set_verdict NO_ADAPTER
    fi
    usb_list | sed 's/^/USB_DEVICE=/'

    if module_loaded; then echo "DRIVER_LOADED=yes"; else echo "DRIVER_LOADED=no"; fi
    echo "AUTORUN_SETTING=$(/sbin/getcfg Misc Autorun -d FALSE 2>/dev/null)"
    echo "DEFAULT_INSTALL_DIR=$(default_dir)"

    is_root || set_verdict NOT_ROOT
    [ $kernel = abi_match ] && set_verdict ABI_MATCH
    set_verdict COMPATIBLE
    echo "VERDICT=$verdict"
    case "$verdict" in COMPATIBLE) return 0 ;; ABI_MATCH) return 2 ;; *) return 1 ;; esac
}

# ---------------------------------------------------------------- install
cmd_install() {
    dir=""; accept_abi=no
    while [ $# -gt 0 ]; do
        case "$1" in
            --dir) dir=${2:-}; shift 2 ;;
            --accept-abi-match) accept_abi=yes; shift ;;
            *) die "unknown option $1" ;;
        esac
    done
    is_root || die "must run as admin (root)"
    out=$(cmd_check); v=$(echo "$out" | sed -n 's/^VERDICT=//p')
    case "$v" in
        COMPATIBLE) ;;
        ABI_MATCH)
            if [ "$accept_abi" != yes ]; then
                echo "$out"
                die "ABI_MATCH: this QTS build was not tested, but its kernel looks identical. Explain this to the user; re-run with --accept-abi-match only if they agree"
            fi ;;
        *) echo "$out"; die "compatibility check says $v - nothing was installed" ;;
    esac
    [ -n "$dir" ] || dir=$(default_dir)
    [ -n "$dir" ] || die "cannot find the default volume; pass --dir /share/<volume>/rtl8852cu-wifi"
    check_dir "$dir"
    echo "INSTALL_DIR=$dir"

    if [ -n "$DRYRUN" ]; then
        echo "DRYRUN: mkdir -p $dir/logs; cp module/8852cu.ko $dir/"
        echo "DRYRUN: write $dir/load-8852cu.sh (W=$dir, EXPECT_VER=$(uname -v))"
        echo "DRYRUN: sh $dir/load-8852cu.sh"
        echo "RESULT=DRYRUN"; return 0
    fi
    mkdir -p "$dir/logs" || die "cannot create $dir"
    cp "$KO_SRC" "$dir/8852cu.ko" || die "copy failed"
    [ "$(md5sum "$dir/8852cu.ko" | awk '{print $1}')" = "$(awk '{print $1}' "$MD5_FILE")" ] || die "md5 mismatch after copy"
    # Keep USB_MODE and PREFER_5G if the user set them by hand in an earlier install.
    um=$(sed -n 's/^USB_MODE=//p' "$dir/load-8852cu.sh" 2>/dev/null)
    case "$um" in auto|0|1) ;; *) um="" ;; esac
    p5=$(sed -n 's/^PREFER_5G=//p' "$dir/load-8852cu.sh" 2>/dev/null)
    case "$p5" in 0|1) ;; *) p5="" ;; esac
    # Pin the loader to this exact kernel: after a QTS update it refuses to load until checked again.
    awk -v w="$dir" -v ver="$(uname -v)" -v um="$um" -v p5="$p5" '
        /^W=/ {print "W=" w; next}
        /^EXPECT_VER=/ {print "EXPECT_VER='\''" ver "'\''"; next}
        /^USB_MODE=/ && um != "" {print "USB_MODE=" um; next}
        /^PREFER_5G=/ && p5 != "" {print "PREFER_5G=" p5; next}
        {print}' "$LOADER_SRC" > "$dir/load-8852cu.sh.new" || die "cannot write loader"
    sh -n "$dir/load-8852cu.sh.new" || die "generated loader has a syntax error"
    chmod +x "$dir/load-8852cu.sh.new" && mv "$dir/load-8852cu.sh.new" "$dir/load-8852cu.sh" || die "cannot write loader"
    case "$um" in 0|1) echo "USB_MODE=$um (kept from the previous install)" ;; esac
    case "$p5" in 0) echo "PREFER_5G=0 (kept from the previous install)" ;; esac

    echo "LOADING=running $dir/load-8852cu.sh (can take a few minutes if QTS NetworkService is busy)"
    log=$dir/logs/boot-load.log
    n0=0; [ -f "$log" ] && n0=$(wc -l < "$log")
    sh "$dir/load-8852cu.sh"; rc=$?
    tail -n +$((n0 + 1)) "$log" 2>/dev/null | sed 's/^/LOADER_LOG=/'
    [ $rc -eq 0 ] || die "loader failed (exit $rc), see $log and dmesg"
    module_loaded || die "8852cu is not loaded"
    [ -d /sys/class/net/wlan0 ] || die "wlan0 did not appear"
    registered || die "wlan0 is not registered with QTS NetworkService"
    echo "NEXT=in QTS close and reopen Network & Virtual Switch, open Wi-Fi, pick a network and type its password there"
    echo "RESULT=OK"
}

# ---------------------------------------------------------------- autorun.sh helpers
MOUNTED=no
AR=""
open_autorun() {   # $1 = rw|ro
    if [ -n "${AUTORUN_FILE:-}" ]; then AR=$AUTORUN_FILE; return 0; fi
    dev="$(/sbin/hal_app --get_boot_pd port_id=0 2>/dev/null)6"
    [ -b "$dev" ] || die "config partition $dev not found"
    if mount | grep -q ' /tmp/config '; then
        MOUNTED=no
    else
        mkdir -p /tmp/config
        if [ "$1" = ro ] || [ -n "$DRYRUN" ]; then
            mount -t ext2 -o ro "$dev" /tmp/config || die "cannot mount $dev on /tmp/config"
        else
            mount -t ext2 "$dev" /tmp/config || die "cannot mount $dev on /tmp/config"
        fi
        MOUNTED=yes
    fi
    AR=/tmp/config/autorun.sh
}
close_autorun() { if [ "$MOUNTED" = yes ]; then sync; umount /tmp/config; MOUNTED=no; fi; }
fail_autorun() { close_autorun; rm -rf "$tmp"; die "$*"; }
strip_block() { awk -v b="$MARK_BEGIN" -v e="$MARK_END" '$0 == b {skip = 1; next} $0 == e {skip = 0; next} !skip' "$1"; }

# ---------------------------------------------------------------- autoload
cmd_autoload() {
    action=${1:-}; [ $# -gt 0 ] && shift
    dir=""; allow=no
    while [ $# -gt 0 ]; do
        case "$1" in
            --dir) dir=${2:-}; shift 2 ;;
            --allow-autorun-setting) allow=yes; shift ;;
            *) die "unknown option $1" ;;
        esac
    done
    [ -n "${AUTORUN_FILE:-}" ] || is_root || die "must run as admin (root)"
    case "$action" in
        enable)  autoload_enable ;;
        disable) autoload_disable ;;
        *) die "usage: sh install.sh autoload enable|disable" ;;
    esac
}

autoload_enable() {
    [ -n "$dir" ] || dir=$(default_dir)
    check_dir "$dir"
    loader=$dir/load-8852cu.sh
    [ -f "$loader" ] || [ -n "$DRYRUN" ] || die "$loader not found - run 'sh install.sh install' first"
    if [ -z "${AUTORUN_FILE:-}" ] && [ "$(/sbin/getcfg Misc Autorun -d FALSE)" != TRUE ]; then
        if [ "$allow" = yes ]; then
            run /sbin/setcfg Misc Autorun TRUE
            echo "AUTORUN_SETTING=TRUE (was off, switched on)"
        else
            echo "AUTORUN_SETTING=FALSE"
            die "AUTORUN_SETTING_OFF: QTS does not run autorun.sh at boot. Ask the user, then re-run with --allow-autorun-setting"
        fi
    fi
    tmp=$(mktemp -d) || die "mktemp failed"
    open_autorun rw
    if [ -s "$AR" ]; then strip_block "$AR" > "$tmp/body"; else printf '#!/bin/sh\n' > "$tmp/body"; fi
    if grep -q 'load-8852cu.sh' "$tmp/body"; then
        grep -n 'load-8852cu.sh' "$tmp/body" | sed 's/^/AUTORUN_EXISTING_REFERENCE=/'
        fail_autorun "autorun.sh already starts load-8852cu.sh outside the managed block; not adding a second hook"
    fi
    cat > "$tmp/block" <<EOF
$MARK_BEGIN
# Load the RTL8852CU USB Wi-Fi driver once the data volume is mounted (runs in the background).
# Managed by install.sh from https://github.com/kokojacket/qnap-rtl8852cu-wifi
QRTL_L=$loader
/bin/setsid /bin/sh -c "i=0; while [ ! -f \$QRTL_L ] && [ \\\$i -lt 180 ]; do i=\\\$((i+1)); sleep 5; done; [ -f \$QRTL_L ] && /bin/sh \$QRTL_L" </dev/null >/dev/null 2>&1 &
$MARK_END
EOF
    # Right after the shebang, so an "exit" further down cannot skip it.
    first=$(head -n 1 "$tmp/body")
    case "$first" in
        '#!'*) { echo "$first"; cat "$tmp/block"; tail -n +2 "$tmp/body"; } > "$tmp/new" ;;
        *)     { echo '#!/bin/sh'; cat "$tmp/block"; cat "$tmp/body"; } > "$tmp/new" ;;
    esac
    sh -n "$tmp/new" || fail_autorun "the new autorun.sh would have a syntax error; nothing changed"
    if [ -n "$DRYRUN" ]; then
        echo "DRYRUN: $AR would become:"; sed 's/^/  | /' "$tmp/new"
    else
        cp "$tmp/new" "$AR" && chmod +x "$AR" || fail_autorun "cannot write $AR"
        echo "AUTORUN_HOOK=added to $AR"
    fi
    close_autorun; rm -rf "$tmp"
    echo "RESULT=OK"
}

autoload_disable() {
    tmp=$(mktemp -d) || die "mktemp failed"
    open_autorun rw
    if [ ! -f "$AR" ]; then
        echo "AUTORUN_HOOK=none (no autorun.sh)"
    elif ! grep -qF "$MARK_BEGIN" "$AR"; then
        echo "AUTORUN_HOOK=none (no managed block)"
    else
        strip_block "$AR" > "$tmp/new"
        if [ -z "$(grep -vE '^[[:space:]]*(#.*)?$' "$tmp/new")" ]; then
            run rm -f "$AR"; echo "AUTORUN_HOOK=removed (autorun.sh had nothing else, deleted it)"
        elif [ -n "$DRYRUN" ]; then
            echo "DRYRUN: $AR would become:"; sed 's/^/  | /' "$tmp/new"
        else
            cp "$tmp/new" "$AR" || fail_autorun "cannot write $AR"
            echo "AUTORUN_HOOK=removed (other content of autorun.sh kept)"
        fi
    fi
    if [ -f "$AR" ] && strip_block "$AR" | grep -q 'load-8852cu.sh'; then
        echo "WARNING=autorun.sh starts load-8852cu.sh outside the managed block (added by hand, left alone):"
        strip_block "$AR" | grep -n 'load-8852cu.sh' | sed 's/^/AUTORUN_MANUAL_REFERENCE=/'
    fi
    close_autorun; rm -rf "$tmp"
    echo "RESULT=OK"
}

# ---------------------------------------------------------------- status
cmd_status() {
    dir=""
    while [ $# -gt 0 ]; do
        case "$1" in --dir) dir=${2:-}; shift 2 ;; *) die "unknown option $1" ;; esac
    done
    [ -n "$dir" ] || dir=$(default_dir)
    echo "INSTALL_DIR=$dir"
    if [ -f "$dir/8852cu.ko" ] && [ -f "$dir/load-8852cu.sh" ]; then echo "INSTALLED_FILES=yes"; else echo "INSTALLED_FILES=no"; fi
    if module_loaded; then echo "MODULE_LOADED=yes"; else echo "MODULE_LOADED=no"; fi
    if [ -d /sys/class/net/wlan0 ]; then
        echo "WLAN0=present $(ip -br addr show wlan0 2>/dev/null | awk '{$1 = ""; print}')"
    else
        echo "WLAN0=absent"
    fi
    if au=$(adapter_usb); then echo "ADAPTER_USB=$au"; else echo "ADAPTER_USB=adapter not plugged in"; fi
    um=$(sed -n 's/^USB_MODE=//p' "$dir/load-8852cu.sh" 2>/dev/null)
    [ -n "$um" ] && echo "USB_MODE=$um (set in $dir/load-8852cu.sh: auto, 0 = stay USB 2, 1 = always try USB 3)"
    if registered; then echo "QTS_REGISTERED=yes"; else echo "QTS_REGISTERED=no"; fi
    if [ -x "$WPA_CLI" ] && [ -d /sys/class/net/wlan0 ]; then
        ws=$($WPA_CLI -i wlan0 status 2>/dev/null)
        echo "$ws" | grep -E '^(ssid|wpa_state|ip_address|wifi_generation)=' | sed 's/^/WIFI_/'
        echo "$ws" | grep -q '^wpa_state=COMPLETED' && echo "WIFI_BAND=$(wifi_band) (QTS may show the protocol as 802.11 b/g/n even on Wi-Fi 6)"
    fi
    p5=$(sed -n 's/^PREFER_5G=//p' "$dir/load-8852cu.sh" 2>/dev/null)
    [ -n "$p5" ] && echo "PREFER_5G=$p5 (set in $dir/load-8852cu.sh: 1 = move to 5 GHz when Wi-Fi connects, 0 = off)"
    if p=$(watch_pid); then echo "BAND_WATCH=running (pid $p)"; else echo "BAND_WATCH=not running"; fi
    echo "AUTORUN_SETTING=$(/sbin/getcfg Misc Autorun -d FALSE 2>/dev/null)"
    if [ -n "${AUTORUN_FILE:-}" ] || is_root; then
        open_autorun ro
        if [ ! -f "$AR" ]; then echo "AUTORUN_HOOK=no (no autorun.sh)"
        elif grep -qF "$MARK_BEGIN" "$AR"; then echo "AUTORUN_HOOK=yes (managed by install.sh)"
        elif grep -q 'load-8852cu.sh' "$AR"; then echo "AUTORUN_HOOK=yes (added by hand)"
        else echo "AUTORUN_HOOK=no"
        fi
        close_autorun
    fi
    echo "CFG80211_SME_WARNINGS_SINCE_BOOT=$(dmesg 2>/dev/null | grep -c 'sme.c:757') (one per Wi-Fi connect is expected and harmless)"
    if [ -f "$dir/logs/boot-load.log" ]; then
        awk '/---- start/ {buf = ""} {buf = buf $0 "\n"} END {printf "%s", buf}' "$dir/logs/boot-load.log" | sed 's/^/LAST_LOADER_RUN=/'
    fi
}

# ---------------------------------------------------------------- uninstall
cmd_uninstall() {
    dir=""; unload=no; purge=no
    while [ $# -gt 0 ]; do
        case "$1" in
            --dir) dir=${2:-}; shift 2 ;;
            --unload) unload=yes; shift ;;
            --purge) purge=yes; shift ;;
            *) die "unknown option $1" ;;
        esac
    done
    is_root || die "must run as admin (root)"
    [ -n "$dir" ] || dir=$(default_dir)
    ( autoload_disable ) | grep -v '^RESULT='
    if p=$(watch_pid); then
        if [ -n "$DRYRUN" ]; then echo "DRYRUN: kill $p (5 GHz watcher)"
        else
            kill "$p"; n=0
            while [ -d "/proc/$p" ] && [ $n -lt 20 ]; do sleep 1; n=$((n + 1)); done
            echo "BAND_WATCH=stopped"
        fi
    fi
    if registered; then
        if [ -n "$DRYRUN" ]; then echo "DRYRUN: $QSH NetworkService.wlan.sta.remove ifname=wlan0"
        else echo "QTS_UNREGISTER=$($QSH NetworkService.wlan.sta.remove ifname=wlan0 2>&1)"; fi
    else
        echo "QTS_UNREGISTER=not registered"
    fi
    if [ "$unload" = yes ] && module_loaded; then
        run ip link set wlan0 down
        run /sbin/rmmod 8852cu && echo "MODULE_UNLOADED=yes"
    fi
    if [ "$purge" = yes ]; then
        if [ -f "$dir/8852cu.ko" ] && [ -f "$dir/load-8852cu.sh" ]; then
            check_dir "$dir"
            run rm -rf "$dir"; echo "PURGED=$dir"
        else
            echo "PURGE_SKIPPED=$dir does not look like an install dir"
        fi
    fi
    if module_loaded && [ "$unload" = no ]; then echo "NEXT=reboot the NAS to unload the driver (or re-run with --unload)"; fi
    if [ -n "$DRYRUN" ]; then echo "RESULT=DRYRUN"; else echo "RESULT=OK"; fi
}

# ---------------------------------------------------------------- main
cmd=${1:-}; [ $# -gt 0 ] && shift
case "$cmd" in
    check)     cmd_check "$@" ;;
    install)   cmd_install "$@" ;;
    autoload)  cmd_autoload "$@" ;;
    status)    cmd_status "$@" ;;
    uninstall) cmd_uninstall "$@" ;;
    *) awk 'NR > 1 && /^#/ {sub(/^# ?/, ""); print; next} NR > 1 {exit}' "$0"; exit 1 ;;
esac
