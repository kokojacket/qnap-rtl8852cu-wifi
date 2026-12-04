#!/bin/sh
# usage: bg.sh <name> <command...>  -> runs detached, logs to $W/logs/<name>.log, exit code to <name>.rc
W=/share/CACHEDEV1_DATA/rtl8852cu-build
n=$1; shift
mkdir -p $W/logs
rm -f $W/logs/$n.rc
setsid sh -c "($*) > $W/logs/$n.log 2>&1; echo \$? > $W/logs/$n.rc" < /dev/null > /dev/null 2>&1 &
echo "started $n"
