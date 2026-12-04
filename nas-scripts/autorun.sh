#!/bin/sh
# --- RTL8852CU USB Wi-Fi (added 2026-12-03) ---------------------------------
# Loads the hand-built 8852cu driver once the data volume is mounted, then
# registers wlan0 with QTS. Details: /share/CACHEDEV1_DATA/rtl8852cu-build/README.txt
# To disable: delete this block (or this file).
L=/share/CACHEDEV1_DATA/rtl8852cu-build/load-8852cu.sh
/bin/setsid /bin/sh -c "i=0; while [ ! -f $L ] && [ \$i -lt 180 ]; do i=\$((i+1)); sleep 5; done; [ -f $L ] && /bin/sh $L" </dev/null >/dev/null 2>&1 &
# ---------------------------------------------------------------------------
exit 0
