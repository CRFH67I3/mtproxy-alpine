#!/bin/sh
# /opt/mtproxy/run.sh
#
# Non-Docker replacement for the ENTRYPOINT of
# https://github.com/dmazhukov/mtproxy-alpine (bin/mtproxy.sh):
#   * generate or reuse the secret
#   * download proxy-multi.conf / proxy-secret from Telegram
#   * exec mtproto-proxy in the FOREGROUND
#
# Started by /etc/init.d/mtproxy under OpenRC's supervise-daemon.
# Settings come from /etc/conf.d/mtproxy (the same env names as the image).

set -eu
umask 077

PROG=/opt/mtproxy/mtproto-proxy
STATE=/var/lib/mtproxy
CONF=$STATE/proxy-multi.conf
SECRET_FILE=$STATE/secret

HTTP_PORT=${HTTP_PORT:-443}
STATISTICS_PORT=${STATISTICS_PORT:-2398}
WORKERS=${WORKERS:-2}
SECRET=${SECRET:-}
TAG=${TAG:-}
EXTERNAL_IP=${EXTERNAL_IP:-}
INTERNAL_IP=${INTERNAL_IP:-}
RUN_USER=${RUN_USER:-nobody}

log() { echo "[mtproxy] $*"; }

mkdir -p "$STATE"

# ---- secret: same precedence as mtproxy.sh --------------------------------
if [ -n "$SECRET" ]; then
	log "[+] Using the explicitly passed secret: '$SECRET'."
elif [ -s "$SECRET_FILE" ]; then
	SECRET=$(cat "$SECRET_FILE")
	log "[+] Using the secret in $SECRET_FILE: '$SECRET'."
else
	SECRET=$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')
	log "[+] No secret passed. Generated one."
	printf '%s\n' "$SECRET" > "$SECRET_FILE"
	chmod 600 "$SECRET_FILE"
fi

if ! printf '%s' "$SECRET" | grep -Eq '^[0-9a-fA-F]{32}(,[0-9a-fA-F]{32}){0,15}$'; then
	log '[F] Bad secret format: 32 hex chars (16 bytes) per secret, comma separated.' >&2
	exit 1
fi
SECRET=$(printf '%s' "$SECRET" | tr '[:upper:]' '[:lower:]')

if [ -n "$TAG" ] && ! printf '%s' "$TAG" | grep -Eq '^[0-9a-fA-F]{32}$'; then
	log '[F] Bad tag format: 32 hex chars (16 bytes).' >&2
	exit 1
fi

# ---- Telegram config: re-fetched on every (re)start, like the image --------
if ! curl -fsS --connect-timeout 10 --max-time 60 -o "$CONF.tmp" \
	https://core.telegram.org/getProxyConfig; then
	log '[F] Cannot download proxy configuration from Telegram servers.' >&2
	exit 2
fi
if [ ! -s "$CONF.tmp" ]; then
	log '[F] Telegram returned an empty proxy configuration.' >&2
	exit 2
fi
mv -f "$CONF.tmp" "$CONF"

if ! curl -fsS --connect-timeout 10 --max-time 60 -o "$STATE/proxy-secret.tmp" \
	https://core.telegram.org/getProxySecret; then
	log '[F] Cannot download proxy secret from Telegram servers.' >&2
	exit 5
fi
if [ ! -s "$STATE/proxy-secret.tmp" ]; then
	log '[F] Telegram returned an empty proxy secret.' >&2
	exit 5
fi
mv -f "$STATE/proxy-secret.tmp" "$STATE/proxy-secret"

# ---- external/internal IP (same logic as mtproxy.sh) ----------------------
if [ -z "$EXTERNAL_IP" ]; then
	EXTERNAL_IP=$(curl -s -4 --connect-timeout 10 --max-time 30 \
		https://digitalresistance.dog/myIp 2>/dev/null || true)
fi
if [ -z "$INTERNAL_IP" ]; then
	INTERNAL_IP=$(ip -4 route get 8.8.8.8 2>/dev/null \
		| awk '/^8\.8\.8\.8/ {for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}' \
		| head -n 1 || true)
fi
if [ -z "$INTERNAL_IP" ]; then
	INTERNAL_IP=$(ip -4 -o addr show scope global 2>/dev/null \
		| awk 'NR == 1 {split($4, a, "/"); print a[1]}' || true)
fi
if [ -z "$EXTERNAL_IP" ] || [ -z "$INTERNAL_IP" ]; then
	log '[F] Cannot determine the external/internal IP address; set EXTERNAL_IP and INTERNAL_IP in /etc/conf.d/mtproxy.' >&2
	exit 3
fi

# ---- print the links, exactly like the container log ----------------------
log '[*] Final configuration:'
if [ -n "$TAG" ]; then log "[*]   Tag: $TAG"; else log '[*]   Tag: no tag'; fi
log "[*]   External IP: $EXTERNAL_IP"
idx=1
for s in $(printf '%s' "$SECRET" | tr ',' ' '); do
	log "[*]   Secret $idx: $s"
	log "[*]   tg:// link for secret $idx: tg://proxy?server=$EXTERNAL_IP&port=$HTTP_PORT&secret=$s"
	log "[*]   t.me link for secret $idx: https://t.me/proxy?server=$EXTERNAL_IP&port=$HTTP_PORT&secret=$s"
	idx=$((idx + 1))
done

# ---- exec (same arguments as the image CMD + ENTRYPOINT) ------------------
set -- --slaves "$WORKERS" \
	--max-special-connections 60000 \
	--allow-skip-dh \
	--http-stats \
	--port "$STATISTICS_PORT" \
	--http-ports "$HTTP_PORT" \
	--aes-pwd "$STATE/proxy-secret" \
	--user "$RUN_USER" \
	--nat-info "$INTERNAL_IP:$EXTERNAL_IP"

for s in $(printf '%s' "$SECRET" | tr ',' ' '); do
	set -- "$@" -S "$s"
done
if [ -n "$TAG" ]; then set -- "$@" -P "$TAG"; fi

log '[+] Starting proxy...'
exec "$PROG" "$@" "$CONF"
