set -e
DK=/share/CACHEDEV1_DATA/.qpkg/container-station/bin/docker
$DK rm -f rtlbuild-env >/dev/null 2>&1 || true
$DK run --name rtlbuild-env rtlbuild/debian:bullseye sh -c '
set -e
cat > /etc/apt/sources.list <<SRC
deb http://mirrors.tuna.tsinghua.edu.cn/debian bullseye main
deb http://mirrors.tuna.tsinghua.edu.cn/debian bullseye-updates main
deb http://archive.debian.org/debian-security bullseye-security main
SRC
apt-get -o Acquire::Check-Valid-Until=false update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends gcc make bc bison flex libelf-dev libssl-dev kmod xz-utils binutils perl python3 cpio ca-certificates file >/dev/null
gcc --version | head -1
'
$DK commit rtlbuild-env rtlbuild/env:1
$DK rm rtlbuild-env
echo ENV_READY
