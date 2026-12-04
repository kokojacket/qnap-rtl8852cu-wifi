#!/bin/bash
# build two stock modules and compare with the NAS originals
source /build/kcflags.env
set -uo pipefail
K=/build/kernel/linux-5.10; cd $K
for d in net/8021q net/wireless; do make -j4 M=$d modules 2>&1 | grep -E 'error|Error' | head -5; done
cmp1() { # name built nas
  b=$(readelf -SW $1 | awk '$2==".gnu.linkonce.this_module"{print $6}'); n=$(readelf -SW $2 | awk '$2==".gnu.linkonce.this_module"{print $6}')
  bt=$(size -A $1 | awk '$1==".text"{print $2}'); nt=$(size -A $2 | awk '$1==".text"{print $2}')
  echo "$(basename $1): struct module size built=0x$b nas=0x$n | .text built=$bt nas=$nt"
  echo "   vermagic built: $(modinfo -F vermagic $1) | nas: $(modinfo -F vermagic $2)"
}
cmp1 net/8021q/8021q.ko /nasmods/5.10.60-qnap/8021q.ko
cmp1 net/wireless/cfg80211.ko /nasmods/5.10.60-qnap/cfg80211.ko
echo "exported symbols diff (cfg80211):"
diff <(nm net/wireless/cfg80211.ko | awk '$3 ~ /^__ksymtab_/{print $3}' | sort) <(nm /nasmods/5.10.60-qnap/cfg80211.ko | awk '$3 ~ /^__ksymtab_/{print $3}' | sort) | head -10; echo "(end diff)"
echo VERIFY_DONE
