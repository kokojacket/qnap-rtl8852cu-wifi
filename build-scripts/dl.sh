set -e
cd /share/CACHEDEV1_DATA/rtl8852cu-build/dl
B='https://downloads.sourceforge.net/project/qosgpl/QNAP%20NAS%20GPL%20Source/QTS%205.2.3'
for f in QTS_Kernel_5.2.3.20250218.0.tar.gz QTS_Kernel_5.2.3.20250218.1.tar.gz; do
  echo "== $f"; curl -fL --retry 3 -sS -o $f "$B/$f"; ls -l $f
done
echo DONE
