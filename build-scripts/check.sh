#!/bin/bash
M=/build/src/rtl8852cu-20251113-main/8852cu.ko
modinfo $M | grep -E '^(vermagic|depends|name|version):'
modinfo -F alias $M | grep -i 'v0BDApC832'
echo "struct module size: 0x$(readelf -SW $M | awk '$2==".gnu.linkonce.this_module"{print $6}')"
echo "undefined symbols: $(nm -u $M | wc -l)"
# symbols available: kernel exports (from /proc/kallsyms __ksymtab_) + cfg80211 exports
nm -u $M | awk '{print $2}' | sort -u > /tmp/need
{ awk '$3 ~ /^__ksymtab_/{sub(/^__ksymtab_/,"",$3); print $3}' /build/logs/kallsyms.txt; nm /nasmods/5.10.60-qnap/cfg80211.ko | awk '$3 ~ /^__ksymtab_/{sub(/^__ksymtab_/,"",$3); print $3}'; } | sort -u > /tmp/have
echo "missing on NAS:"; comm -23 /tmp/need /tmp/have | head -30; echo "(end)"
