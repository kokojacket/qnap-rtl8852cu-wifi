#!/bin/bash
set -euo pipefail
K=/build/kernel/linux-5.10; cd $K
merge() { python3 - "$1" "$2" <<'PY'
import re,sys
def sym(l):
    m=re.match(r'^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?:=| is not set)',l); return m.group(1) if m else None
base=open('QNAP/x86_64.cfg').read().splitlines()
plat=open('QNAP/%s.cfg'%sys.argv[1]).read().splitlines()
ov={sym(l):l for l in plat if sym(l)}
out=[l for l in base if sym(l) not in ov]+list(ov.values())
open(sys.argv[2],'w').write('\n'.join(out)+'\n')
PY
}
norm() { grep -E '^(CONFIG_|# CONFIG_)' "$1" | grep -vE 'CONFIG_(CC_|GCC_|LD_|AS_|CLANG|TOOLCHAIN|RUSTC|PAHOLE)' | sort; }
echo "== [check] x86_64+X86_PARKER vs QNAP's own TS-X55U config (.config.old)"
[ -f .config.qnap-parker ] || cp .config.old .config.qnap-parker
merge X86_PARKER /tmp/parker.cfg
cp /tmp/parker.cfg .config; make olddefconfig >/dev/null 2>&1
echo "differences: $(diff <(norm .config) <(norm .config.qnap-parker) | grep -c '^[<>]' || true)"
diff <(norm .config) <(norm .config.qnap-parker) | grep '^[<>]' | head -20 || true
echo "== build JASPERLAKE config"
merge X86_JASPERLAKE /build/logs/config.jasper.merged
cp /build/logs/config.jasper.merged .config; make olddefconfig >/dev/null 2>&1
echo "olddefconfig changed: $(diff <(norm /build/logs/config.jasper.merged) <(norm .config) | grep -c '^[<>]' || true) lines"
diff <(norm /build/logs/config.jasper.merged) <(norm .config) | grep '^[<>]' | head -20 || true
cp .config /build/logs/config.jasper.final
echo "== jasper vs parker differences in net/wireless/usb/module areas:"
diff <(norm .config.qnap-parker) <(norm .config) | grep '^[<>]' | grep -iE 'NET|WLAN|WIRELESS|80211|USB|MODULE|RFKILL|SMP|PREEMPT|HZ|NR_CPUS|KASAN|LOCKDEP|DEBUG' | head -30 || true
grep -E '^(# )?CONFIG_(MODVERSIONS|MODULE_SIG|SMP|PREEMPT_NONE|MODULE_UNLOAD|CFG80211|CFG80211_WEXT|MAC80211|NR_CPUS|MACH_QNAPTS)[= ]' .config || true
echo "kernelrelease: $(make -s kernelrelease)"
echo "== modules_prepare"
make -j4 modules_prepare 2>&1 | tail -4
echo PREP_DONE
