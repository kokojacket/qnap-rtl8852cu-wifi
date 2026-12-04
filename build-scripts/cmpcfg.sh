#!/bin/bash
set -euo pipefail
cd /build; mkdir -p ref
R=ref/GPL_QTS/src/linux-5.10
[ -f $R/include/config/auto.conf ] || cat dl/QTS_Kernel_5.2.3.20250218.0.tar.gz dl/QTS_Kernel_5.2.3.20250218.1.tar.gz | tar xzf - -C ref GPL_QTS/src/linux-5.10/include/config/auto.conf GPL_QTS/src/linux-5.10/include/generated/autoconf.h
cd kernel/linux-5.10
python3 - <<'PY'
import re
def sym(l):
    m=re.match(r'^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?:=| is not set)',l); return m.group(1) if m else None
base=open('QNAP/x86_64.cfg').read().splitlines(); plat=open('QNAP/X86_PARKER.cfg').read().splitlines()
ov={sym(l):l for l in plat if sym(l)}
open('/tmp/parker.config','w').write('\n'.join([l for l in base if sym(l) not in ov]+list(ov.values()))+'\n')
PY
KCONFIG_CONFIG=/tmp/parker.config make olddefconfig >/dev/null 2>&1
python3 - /tmp/parker.config /build/$R/include/config/auto.conf <<'PY'
import re,sys
def load(p):
    d={}
    for l in open(p):
        m=re.match(r'^(CONFIG_[A-Za-z0-9_]+)=(.*)$',l.strip())
        if m and m.group(2)!='n': d[m.group(1)]=m.group(2)
    return d
mine,ref=load(sys.argv[1]),load(sys.argv[2])
cc=re.compile(r'CONFIG_(CC_|GCC_|LD_|AS_|CLANG|TOOLCHAIN|PAHOLE|HAVE_.*GCC|.*_GCC_PLUGIN|STACKPROTECTOR|RETPOLINE|INIT_STACK|CC_HAS)')
d=[(k,mine.get(k),ref.get(k)) for k in sorted(set(mine)|set(ref)) if mine.get(k)!=ref.get(k)]
print('PARKER semantic diffs total:',len(d),' non-compiler:',sum(1 for x in d if not cc.match(x[0])))
for k,a,b in d: print(('   ' if cc.match(k) else ' ! '),k,'mine=',a,'qnap=',b)
PY
