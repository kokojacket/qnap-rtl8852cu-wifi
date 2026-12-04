#!/bin/bash
source /build/kcflags.env
set -uo pipefail
K=/build/kernel/linux-5.10
echo "== cfg80211 imports diff (built vs NAS):"
diff <(nm -u $K/net/wireless/cfg80211.ko | awk '{print $2}' | sort) <(nm -u /nasmods/5.10.60-qnap/cfg80211.ko | awk '{print $2}' | sort) | grep '^[<>]' | head -20; echo "(end)"
echo "== cfg80211 params: built=[$(modinfo -F parm $K/net/wireless/cfg80211.ko | cut -d: -f1 | sort | tr '\n' ' ')] nas=[$(modinfo -F parm /nasmods/5.10.60-qnap/cfg80211.ko | cut -d: -f1 | sort | tr '\n' ' ')]"
cd /build/src/rtl8852cu-20251113-main
echo "== building 8852cu.ko"
date
make -j4 KSRC=$K KVER=5.10.60-qnap ARCH=x86_64 CROSS_COMPILE= 2>&1 | grep -vE '^\s+(CC|LD|MODPOST|AR)\b' | tail -60
date
ls -l *.ko 2>&1
