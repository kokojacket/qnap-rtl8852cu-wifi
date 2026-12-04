#!/bin/sh
# Boot-time loader for the hand-built RTL8852CU (0bda:c832) USB Wi-Fi driver.
# Called from /tmp/config/autorun.sh (config partition /dev/mmcblk0p6).
# DRYRUN=1 sh load-8852cu.sh   -> only print/log what would be done.
# sh load-8852cu.sh band-watch -> the 5 GHz watcher (see PREFER_5G); this script starts it itself.
W=/share/CACHEDEV1_DATA/rtl8852cu-build
LOG=$W/logs/boot-load.log
KO=$W/8852cu.ko
# Only load on the exact kernel this module was built and verified for.
EXPECT_REL='5.10.60-qnap'
EXPECT_VER='#1 SMP Fri Mar 21 01:07:02 CST 2025'
QSH=/usr/local/sbin/qsh
# USB 3: the adapter powers up in USB 2 mode (480M); the driver can switch it to USB 3 when it loads.
#   auto = switch if the adapter's port has a USB 3 half (sysfs port/peer), 1 = always try, 0 = never.
#   The switch is tried at most once per load: if USB 3 fails the adapter comes back as USB 2.
USB_MODE=auto
# 5 GHz: if the Wi-Fi network has a 2.4 GHz and a 5 GHz access point under one name, move to 5 GHz
# each time Wi-Fi connects, and check once more 5 minutes later. 1 = on, 0 = off.
#   Needed because this driver reports no usable signal strength, so wpa_supplicant picks a band blindly.
PREFER_5G=1
WPA_CLI=/usr/local/bin/wpa_cli
PROC=/proc/net/rtl8852cu/wlan0
WATCH_PID=/var/run/rtl8852cu-band-watch.pid
mkdir -p $W/logs
log() { echo "$(date '+%F %T') $*" >> $LOG; [ -z "$DRYRUN" ] || echo "$*"; }
adapter_dir() {
    for d in /sys/bus/usb/devices/*; do
        [ "$(cat $d/idVendor 2>/dev/null)" = "0bda" ] && [ "$(cat $d/idProduct 2>/dev/null)" = "c832" ] && { echo $d; return 0; }
    done
    return 1
}
adapter_present() { adapter_dir > /dev/null; }
usb_speed() { d=$(adapter_dir) && cat $d/speed 2>/dev/null; }
# value for rtw_switch_usb_mode: 1 = switch to USB 3 now, 0 = leave as is
switch_mode() {
    d=$(adapter_dir) || { echo 0; return; }
    case "$(cat $d/speed 2>/dev/null)" in 5000|10000|20000) echo 0; return ;; esac   # already USB 3
    case "$USB_MODE" in
        0) echo 0 ;;
        1) echo 1 ;;
        *) if [ -e $d/port/peer ]; then echo 1; else echo 0; fi ;;
    esac
}

# ---- 5 GHz watcher ------------------------------------------------------------------------------
now() { cut -d. -f1 /proc/uptime; }
wpa() { $WPA_CLI -i wlan0 "$@" 2>/dev/null; }
wpa_val() { wpa status | sed -n "s/^$1=//p"; }
# Channel of the current link as the driver sees it (wpa_supplicant's freq is always 0 with this driver).
cur_ch() { sed -n 's/^cur_channel=\([0-9]*\).*/\1/p' $PROC/ap_info 2>/dev/null; }
# BSSID of a 5 GHz access point with the current network's name, from a fresh scan.
find_5g() {
    s=$(wpa_val ssid); [ -n "$s" ] || return 1
    i=0
    while [ $i -lt 3 ]; do
        i=$((i + 1))
        wpa scan > /dev/null; sleep 10
        b=$(wpa scan_results | awk -F'\t' -v s="$s" 'NR > 1 && $5 == s && $2 > 4900 && $2 < 5900 {print $1; exit}')
        [ -n "$b" ] && { echo $b; return 0; }
    done
    return 1
}
# Reassociate to access point $1. Returns 0 once connected on 5 GHz; otherwise lets wpa_supplicant
# pick again. The BSSID is only pinned for the move, so later reconnects can still use either band.
move_5g() {
    id=$(wpa_val id); [ -n "$id" ] || return 1
    wpa bssid $id $1 > /dev/null
    wpa reassociate > /dev/null
    r=1; n=0
    while [ $n -lt 15 ]; do
        sleep 2; n=$((n + 1))
        if [ "$(wpa_val wpa_state)" = COMPLETED ] && [ "$(cur_ch)" -gt 14 ] 2>/dev/null; then r=0; break; fi
    done
    wpa bssid $id 00:00:00:00:00:00 > /dev/null
    [ $r = 0 ] || wpa reassociate > /dev/null
    return $r
}
# On 2.4 GHz: move to a 5 GHz access point with the same name, if there is one. $1 = why we look.
try_5g() {
    ch=$(cur_ch)
    [ "${ch:-0}" -gt 14 ] 2>/dev/null && return 0
    if [ "$(now)" -lt $hold ]; then
        log "5G: $1 on 2.4 GHz ch $ch; 5 GHz failed in the last 30 min, not trying now"
        return 0
    fi
    case "$(wpa get_network "$(wpa_val id)" bssid)" in *:*) return 0 ;; esac   # pinned to one AP in its config
    if ! b=$(find_5g); then log "5G: $1 on 2.4 GHz ch $ch; no 5 GHz access point with this name"; return 0; fi
    # The scan alone can make wpa_supplicant roam to 5 GHz: let the link settle, then look again.
    sleep 3; n=0
    while [ "$(wpa_val wpa_state)" != COMPLETED ] && [ $n -lt 20 ]; do sleep 1; n=$((n + 1)); done
    if [ "$(cur_ch)" -gt 14 ] 2>/dev/null || move_5g $b; then
        prev=$(wpa_val bssid); switched=$(now)
        log "5G: $1 on 2.4 GHz ch $ch; moved to 5 GHz ch $(cur_ch)"
    else
        hold=$(($(now) + 1800))
        log "5G: $1 on 2.4 GHz ch $ch; 5 GHz did not connect, not trying again for 30 min"
    fi
}
band_watch() {
    echo $$ > $WATCH_PID
    trap 'wpa bssid "$(wpa_val id)" 00:00:00:00:00:00 > /dev/null; rm -f $WATCH_PID; exit 0' TERM INT
    prev=""; recheck=0; switched=0; hold=0
    while :; do
        sleep 10
        if [ "$(wpa_val wpa_state)" != COMPLETED ]; then prev=""; continue; fi
        b=$(wpa_val bssid); t=$(now)
        if [ "$b" != "$prev" ]; then              # a new connection: boot, reconnect, roam
            prev=$b
            ch=$(cur_ch)
            if [ $switched -gt 0 ] && [ $((t - switched)) -lt 600 ] && [ "${ch:-0}" -le 14 ] 2>/dev/null; then
                hold=$((t + 1800))                # the 5 GHz link we moved to fell back within 10 min
                log "5G: 5 GHz link fell back to 2.4 GHz within 10 min, staying on 2.4 GHz"
            fi
            switched=0
            try_5g connected
            recheck=$(($(now) + 300))
        elif [ $recheck -gt 0 ] && [ $t -ge $recheck ]; then
            recheck=0
            try_5g "5 min later"
        fi
    done
}
# (Re)start the watcher, so a re-run of this script picks up a changed PREFER_5G.
start_band_watch() {
    old=$(cat $WATCH_PID 2>/dev/null)
    if [ -n "$old" ] && grep -q band-watch /proc/$old/cmdline 2>/dev/null; then
        kill $old; n=0
        while [ -d /proc/$old ] && [ $n -lt 20 ]; do sleep 1; n=$((n + 1)); done
    fi
    rm -f $WATCH_PID
    if [ "$PREFER_5G" = 1 ]; then
        /bin/setsid /bin/sh $W/load-8852cu.sh band-watch < /dev/null > /dev/null 2>&1 &
        log "5G: watcher started (PREFER_5G=1)"
    else
        log "5G: PREFER_5G=$PREFER_5G, watcher not started"
    fi
}
[ "$1" = band-watch ] && { band_watch; exit 0; }

# ---- load ---------------------------------------------------------------------------------------
log "---- start${DRYRUN:+ (DRYRUN)} uptime=$(cut -d' ' -f1 /proc/uptime)s"
if [ "$(uname -r)" != "$EXPECT_REL" ] || [ "$(uname -v)" != "$EXPECT_VER" ]; then
    log "kernel changed: $(uname -r) $(uname -v) -- NOT loading 8852cu. Rebuild/recheck the driver first."
    exit 1
fi
[ -f "$KO" ] || { log "module file $KO missing"; exit 1; }

if /sbin/lsmod | grep -q '^8852cu '; then
    log "8852cu already loaded"
else
    n=0
    until adapter_present; do
        n=$((n+1)); [ $n -gt 60 ] && { log "adapter 0bda:c832 not plugged in; giving up"; exit 1; }
        sleep 5
    done
    m=$(switch_mode)
    log "USB: adapter at $(usb_speed)M, USB_MODE=$USB_MODE -> rtw_switch_usb_mode=$m"
    if [ -n "$DRYRUN" ]; then
        log "would run: insmod $KO rtw_switch_usb_mode=$m"
    else
        /sbin/lsmod | grep -q '^cfg80211 ' || /sbin/insmod /lib/modules/5.10.60-qnap/cfg80211.ko
        if /sbin/insmod $KO rtw_switch_usb_mode=$m; then log "insmod 8852cu ok"; else log "insmod 8852cu FAILED"; exit 1; fi
        # The switch already happened inside insmod. Turn it off so that if USB 3 does not come up and
        # the adapter returns as USB 2, the driver does not switch it again (and again).
        [ "$m" = 1 ] && echo 0 > /sys/module/8852cu/parameters/rtw_switch_usb_mode
    fi
fi

if [ -n "$DRYRUN" ]; then
    log "would run: hal_dev_pos --scan_wifi; ifconfig wlan0 up; qsh new_wlan_config; qsh autoconnect"
    log "would start the 5 GHz watcher: PREFER_5G=$PREFER_5G"
    log "done (DRYRUN)"; exit 0
fi

n=0
until [ -d /sys/class/net/wlan0 ]; do
    n=$((n+1)); [ $n -gt 30 ] && { log "wlan0 did not appear"; exit 1; }
    sleep 2
done
log "USB: adapter at $(usb_speed)M"

# Register with QTS NetworkService (same steps as connect_wireless in /etc/init.d/wireless_modules.sh).
/sbin/hal_dev_pos --scan_wifi > /var/log/hal_dev_pos.log 2>&1
/sbin/ifconfig wlan0 up
n=0
while :; do
    r=$($QSH NetworkService.api.new_wlan_config ifname=wlan0 2>&1)
    case "$r" in *'"error":0'*) break ;; esac
    n=$((n+1)); [ $n -gt 60 ] && { log "NetworkService not ready, last reply: $r"; exit 1; }
    sleep 5
done
log "new_wlan_config: $r"
# Skip when already connected (re-run by hand): autoconnect would drop Wi-Fi for ~15 s.
if [ "$(/usr/local/bin/wpa_cli -i wlan0 status 2>/dev/null | sed -n 's/^wpa_state=//p')" = COMPLETED ]; then
    log "already connected, autoconnect skipped"
else
    log "autoconnect: $($QSH NetworkService.wlan.sta.autoconnect ifname=wlan0 2>&1)"
fi
start_band_watch
log "done"
