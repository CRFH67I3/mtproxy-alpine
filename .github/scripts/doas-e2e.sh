#!/bin/sh
# Runs inside a throwaway Alpine 3.25 container.
# Exercises the non-root paths of install.sh / uninstall.sh: automatic doas
# re-exec (never sudo), explicit MTPROXY_* propagation, and --yes forwarding.
set -eu

apk add --no-cache openrc >/dev/null
mkdir -p /run/openrc
echo default > /run/openrc/softlevel

adduser -D -s /bin/sh builder
cp -a /src /home/builder/mtproxy-src
chown -R builder:builder /home/builder/mtproxy-src

# 1. Without doas installed, a non-root invocation must fail with a clear
#    message and must not try sudo.
if su -s /bin/sh builder <<'NO_DOAS' >/tmp/no-doas.log 2>&1
cd /home/builder/mtproxy-src
MTPROXY_ASSUME_YES=1 sh install.sh
NO_DOAS
then
	echo "installer unexpectedly succeeded without root or doas" >&2
	cat /tmp/no-doas.log >&2
	exit 1
fi
grep -q 'doas' /tmp/no-doas.log
grep -q 'sudo' /tmp/no-doas.log

# 2. Configure passwordless doas for the test user and run the installer as
#    that user. The script itself must choose doas and preserve its settings.
apk add --no-cache doas >/dev/null
printf 'permit nopass builder as root\n' > /etc/doas.conf
chmod 600 /etc/doas.conf

su -s /bin/sh builder <<'WITH_DOAS'
set -eu
cd /home/builder/mtproxy-src
export MTPROXY_ASSUME_YES=1
export MTPROXY_ALLOW_UNTESTED_ALPINE=1
export MTPROXY_PORT=18444
export MTPROXY_STATS_PORT=12399
export MTPROXY_INTERNAL_IP=127.0.0.1
export MTPROXY_EXTERNAL_IP=127.0.0.1
export MTPROXY_WAIT_SECONDS=60

sh install.sh
test -x /opt/mtproxy/mtproto-proxy
test -s /var/lib/mtproxy/secret
test -s /var/lib/mtproxy/installer-packages
curl -fsS http://127.0.0.1:12399/stats | grep -q '^version'

cd /
sh /home/builder/mtproxy-src/uninstall.sh --yes
WITH_DOAS

test ! -e /etc/init.d/mtproxy
test ! -e /etc/conf.d/mtproxy
test ! -e /opt/mtproxy
test ! -e /var/lib/mtproxy
test ! -e /home/builder/mtproxy-src
echo "doas e2e OK"
