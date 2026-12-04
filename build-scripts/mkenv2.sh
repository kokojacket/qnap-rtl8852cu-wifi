set -e
DK=/share/CACHEDEV1_DATA/.qpkg/container-station/bin/docker
$DK start -a rtlbuild-env
$DK commit rtlbuild-env rtlbuild/env:1
$DK rm rtlbuild-env
echo ENV_READY
