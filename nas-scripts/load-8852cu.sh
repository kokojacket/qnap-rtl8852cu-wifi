#!/bin/sh
# Boot-time loader for the hand-built RTL8852CU (0bda:c832) USB Wi-Fi driver.
# Called from /tmp/config/autorun.sh (config partition /dev/mmcblk0p6).
# DRYRUN=1 sh load-8852cu.sh   -> only print/log what would be done.
W=/share/CACHEDEV1_DATA/rtl8852cu-build
LOG=$W/logs/boot-load.log
KO=$W/8852cu.ko
# Only load on the exact kernel this module was built and verified for.
EXPECT_REL='5.10.60-qnap'
EXPECT_VER='#1 SMP Fri Mar 21 01:07:02 CST 2025'
QSH=/usr/local/sbin/qsh
mkdir -p $W/logs
log() { echo "$(date '+%F %T') $*" >> $LOG; [ -z "$DRYRUN" ] || echo "$*"; }
adapter_present() {
    for d in /sys/bus/usb/devices/*; do
        [ "$(cat $d/idVendor 2>/dev/null)" = "0bda" ] && [ "$(cat $d/idProduct 2>/dev/null)" = "c832" ] && return 0
    done
    return 1
}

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
    if [ -n "$DRYRUN" ]; then
        log "would run: insmod $KO rtw_switch_usb_mode=0"
    else
        /sbin/lsmod | grep -q '^cfg80211 ' || /sbin/insmod /lib/modules/5.10.60-qnap/cfg80211.ko
        if /sbin/insmod $KO rtw_switch_usb_mode=0; then log "insmod 8852cu ok"; else log "insmod 8852cu FAILED"; exit 1; fi
    fi
fi

if [ -n "$DRYRUN" ]; then
    log "would run: hal_dev_pos --scan_wifi; ifconfig wlan0 up; qsh new_wlan_config; qsh autoconnect"
    log "done (DRYRUN)"; exit 0
fi

n=0
until [ -d /sys/class/net/wlan0 ]; do
    n=$((n+1)); [ $n -gt 30 ] && { log "wlan0 did not appear"; exit 1; }
    sleep 2
done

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
log "done"
