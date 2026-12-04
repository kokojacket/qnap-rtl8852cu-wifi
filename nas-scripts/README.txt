RTL8852CU (0bda:c832) driver for QTS 5.2.x / kernel 5.10.60-qnap (TS-464C2, X86_JASPERLAKE)
Driver: morrownr/rtl8852cu-20251113 (Realtek v1.19.22). Built against QNAP GPL kernel source QTS 5.2.3.

Load (as admin):   insmod /share/CACHEDEV1_DATA/rtl8852cu-build/8852cu.ko rtw_switch_usb_mode=0   (1 = switch the adapter to USB 3; load-8852cu.sh decides this automatically, see USB_MODE)
Unload:            ip link set wlan0 down; rmmod 8852cu
Scan:              ip link set wlan0 up; /usr/local/bin/iw dev wlan0 scan | grep SSID

Not persistent: the module is gone after a reboot.
After a QTS firmware update, do not load this .ko again until it has been rebuilt/rechecked
against the new kernel (vermagic would still match, but internals may change).

Auto-load at boot (added 2026-12-03):
  /tmp/config/autorun.sh on the config partition (mount -t ext2 /dev/mmcblk0p6 /tmp/config)
  starts load-8852cu.sh in the background once this folder is available. QTS setting Misc/Autorun = TRUE.
  load-8852cu.sh refuses to load if `uname -r`/`uname -v` differ from the kernel it was verified on.
  Log: logs/boot-load.log      Dry run: DRYRUN=1 sh load-8852cu.sh
  PREFER_5G=1 in load-8852cu.sh: it also starts `load-8852cu.sh band-watch` in the background, which
  moves Wi-Fi from 2.4 to 5 GHz (same network name) each time it connects and once more 5 min later.
  Disable: mount the partition, delete autorun.sh (or its RTL8852CU block), umount.
Known issue: each Wi-Fi connect logs a cfg80211 WARNING (sme.c:757, __cfg80211_connect_result);
  non-fatal, the link works (wpa_supplicant COMPLETED), but `iw dev wlan0 link` shows "Not connected".
