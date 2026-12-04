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
# USB 3: the adapter powers up in USB 2 mode (480M); the driver can switch it to USB 3 when it loads.
#   auto = switch if the adapter's port has a USB 3 half (sysfs port/peer), 1 = always try, 0 = never.
#   The switch is tried at most once per load: if USB 3 fails the adapter comes back as USB 2.
USB_MODE=auto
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
log "done"
