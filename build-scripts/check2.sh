#!/bin/bash
M=/build/src/rtl8852cu-20251113-main/8852cu.ko
nm -u $M | awk '{print $2}' | sort -u > /tmp/need
{ awk '$2 ~ /^[TDRBW]$/ && NF==3 {print $3}' /build/logs/kallsyms.txt; nm /nasmods/5.10.60-qnap/cfg80211.ko | awk '$3 ~ /^__ksymtab_/{sub(/^__ksymtab_/,"",$3); print $3}'; } | sort -u > /tmp/have
awk '{print $2}' /build/kernel/linux-5.10/Module.symvers | sort -u > /tmp/exported
echo "needed: $(wc -l < /tmp/need)"
echo "not present in running NAS kernel or cfg80211:"; comm -23 /tmp/need /tmp/have; echo "(end)"
echo "present but not in QNAP Module.symvers export list:"; comm -23 /tmp/need /tmp/exported | comm -23 - <(nm /nasmods/5.10.60-qnap/cfg80211.ko | awk '$3 ~ /^__ksymtab_/{sub(/^__ksymtab_/,"",$3); print $3}' | sort -u); echo "(end)"
