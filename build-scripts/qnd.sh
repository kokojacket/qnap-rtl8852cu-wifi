#!/bin/bash
cd /build/kernel/linux-5.10
REF=/build/ref/GPL_QTS/src/linux-5.10/include/config/auto.conf
for s in $(grep -rhoE 'CONFIG_QND_[A-Z0-9_]+' include arch/x86/include --exclude-dir=generated --exclude-dir=config | sed 's/_MODULE$//' | sort -u); do
  n=${s#CONFIG_}
  echo "$s | files: $(grep -rlE "\b$s(_MODULE)?\b" include arch/x86/include --exclude-dir=generated --exclude-dir=config | tr '\n' ' ')| parker=$(grep "^$s=" $REF | cut -d= -f2) | mine=$(grep "^$s=" .config | cut -d= -f2) | kconfig=$(grep -rlE "^\s*config $n\s*$" --include='Kconfig*' . | head -1)"
done
