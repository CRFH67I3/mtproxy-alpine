#!/bin/sh
if [ -n "$DEBUG" ]; then set -x; fi
mkdir /data 2>/dev/null >/dev/null

if [ -z "$WORKERS" ]; then
  WORKERS=2
fi

if [ -z "$STATISTICS_PORT" ]; then
  STATISTICS_PORT=2398
fi

if [ -z "$HTTP_PORT" ]; then
  HTTP_PORT=443
fi

if [ -z "$RUN_USER" ]; then
  RUN_USER=nobody
fi

echo "####"
echo "#### Telegram Proxy"
echo "####"
echo
SECRET_CMD=""
if [ -n "$SECRET" ]; then
  echo "[+] Using the explicitly passed secret: '$SECRET'."
elif [ -f /data/secret ]; then
  SECRET="$(cat /data/secret)"
  echo "[+] Using the secret in /data/secret: '$SECRET'."
else
  if [ -n "$SECRET_COUNT" ]; then
    if [ "$SECRET_COUNT" -lt 1 ] || [ "$SECRET_COUNT" -gt 16 ]; then
      echo "[F] Can generate between 1 and 16 secrets."
      exit 5
    fi
  else
    SECRET_COUNT="1"
  fi

  echo "[+] No secret passed. Will generate $SECRET_COUNT random ones."
  SECRET="$(dd if=/dev/urandom bs=16 count=1 2>&1 | od -tx1  | head -n1 | tail -c +9 | tr -d ' ')"
  for _ in $(seq 2 "$SECRET_COUNT"); do
    SECRET="$SECRET,$(dd if=/dev/urandom bs=16 count=1 2>&1 | od -tx1  | head -n1 | tail -c +9 | tr -d ' ')"
  done
fi

if echo "$SECRET" | grep -qE '^[0-9a-fA-F]{32}(,[0-9a-fA-F]{32}){0,15}$'; then
  SECRET="$(echo "$SECRET" | tr '[:upper:]' '[:lower:]')"
  SECRET_CMD="-S $(echo "$SECRET" | sed 's/,/ -S /g')"
  echo -- "$SECRET_CMD" > /data/secret_cmd
  echo "$SECRET" > /data/secret
else
  echo '[F] Bad secret format: should be 32 hex chars (for 16 bytes) for every secret; secrets should be comma-separated.'
  exit 1
fi

if [ -n "$TAG" ]; then
  echo "[+] Using the explicitly passed tag: '$TAG'."
fi

TAG_CMD=""
if [ -n "$TAG" ]; then
  if echo "$TAG" | grep -qE '^[0-9a-fA-F]{32}$'; then
    TAG="$(echo "$TAG" | tr '[:upper:]' '[:lower:]')"
    TAG_CMD="-P $TAG"
  else
    echo '[!] Bad tag format: should be 32 hex chars (for 16 bytes).'
    echo '[!] Continuing.'
  fi
fi

REMOTE_CONFIG=/data/proxy-multi.conf
if ! curl -fsS --connect-timeout 10 --max-time 60 -o "${REMOTE_CONFIG}.tmp" \
	https://core.telegram.org/getProxyConfig; then
  echo '[F] Cannot download proxy configuration from Telegram servers.'
  rm -f "${REMOTE_CONFIG}.tmp"
  exit 2
fi
if [ ! -s "${REMOTE_CONFIG}.tmp" ]; then
  echo '[F] Telegram returned an empty proxy configuration.'
  rm -f "${REMOTE_CONFIG}.tmp"
  exit 2
fi
mv -f "${REMOTE_CONFIG}.tmp" "${REMOTE_CONFIG}"

REMOTE_SECRET=/data/proxy-secret
if ! curl -fsS --connect-timeout 10 --max-time 60 -o "${REMOTE_SECRET}.tmp" \
	https://core.telegram.org/getProxySecret; then
  echo '[F] Cannot download proxy secret from Telegram servers.'
  rm -f "${REMOTE_SECRET}.tmp"
  exit 5
fi
if [ ! -s "${REMOTE_SECRET}.tmp" ]; then
  echo '[F] Telegram returned an empty proxy secret.'
  rm -f "${REMOTE_SECRET}.tmp"
  exit 5
fi
mv -f "${REMOTE_SECRET}.tmp" "${REMOTE_SECRET}"

if [ -n "$EXTERNAL_IP" ]; then
  echo "[+] Using the explicitly passed external IP: ${EXTERNAL_IP}."
else
  EXTERNAL_IP="$(curl -fsS -4 --connect-timeout 10 --max-time 30 "https://digitalresistance.dog/myIp" 2>/dev/null || true)"
  if [ -z "$EXTERNAL_IP" ]; then
    echo "[F] Cannot determine external IP address."
    exit 3
  else
    echo "[+] Using the detected external IP: ${EXTERNAL_IP}."
  fi
fi

if [ -n "$INTERNAL_IP" ]; then
  echo "[+] Using the explicitly passed internal IP: ${INTERNAL_IP}."
else
  INTERNAL_IP="$(ip -4 route get 8.8.8.8 2>/dev/null \
    | awk '/^8\.8\.8\.8/ {for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}' \
    | head -n 1 || true)"
  if [ -z "$INTERNAL_IP" ]; then
    INTERNAL_IP="$(ip -4 -o addr show scope global 2>/dev/null \
      | awk 'NR == 1 {split($4, a, "/"); print a[1]}' || true)"
  fi
  if [ -z "$INTERNAL_IP" ]; then
    echo "[F] Cannot determine internal IP address."
    exit 4
  else
    echo "[+] Using the detected internal IP: ${INTERNAL_IP}."
  fi
fi

echo "[*] Final configuration:"
I=1
echo "$SECRET" | tr ',' '\n' | while IFS= read -r S; do
  echo "[*]   Secret $I: $S"
  echo "[*]   tg:// link for secret $I auto configuration: tg://proxy?server=${EXTERNAL_IP}&port=${HTTP_PORT}&secret=${S}"
  echo "[*]   t.me link for secret $I: https://t.me/proxy?server=${EXTERNAL_IP}&port=${HTTP_PORT}&secret=${S}"
  I=$((I + 1))
done

[ -n "$TAG" ] && echo "[*]   Tag: $TAG" || echo "[*]   Tag: no tag"
echo "[*]   External IP: ${EXTERNAL_IP}"
echo
echo '[+] Starting proxy...'
sleep 1

# shellcheck disable=SC2086  # SECRET_CMD / TAG_CMD intentionally expand to extra arguments
exec /mtproxy/mtproto-proxy "$@" --port "${STATISTICS_PORT}" --http-ports "${HTTP_PORT}" --aes-pwd "${REMOTE_SECRET}" --user "${RUN_USER}" "${REMOTE_CONFIG}" --nat-info "$INTERNAL_IP:$EXTERNAL_IP" ${SECRET_CMD} ${TAG_CMD}
