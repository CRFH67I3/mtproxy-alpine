#!/bin/sh
# mtproxy-alpine 一键安装 / 更新脚本（Alpine Linux + OpenRC，不使用 Docker）
#
# 用法：sh install.sh
#       MTPROXY_PORT=8443 sh install.sh
#
# 做的事：检查环境 -> 安装依赖 -> 询问端口 -> 编译固定 commit 的 mtproxy
#         -> 安装 OpenRC 服务 -> 启动 -> 输出 tg:// 链接和终端二维码。

set -u

REPO_URL="https://github.com/CRFH67I3/mtproxy-alpine.git"
MTPROXY_GIT="${MTPROXY_UPSTREAM_URL:-https://github.com/TelegramMessenger/MTProxy.git}"
MTPROXY_COMMIT="${MTPROXY_COMMIT:-96cfd2faeeb6f0c98a79b5d2c5f1dc94fdff3806}"

CONF=/etc/conf.d/mtproxy
INITS=/etc/init.d/mtproxy
BIN=/opt/mtproxy/mtproto-proxy
STATE=/var/lib/mtproxy
LOG=/var/log/mtproxy.log
RUNSH=/opt/mtproxy/run.sh
LOGROT=/etc/logrotate.d/mtproxy
MANIFEST="$STATE/installer-packages"
WAIT_SECONDS="${MTPROXY_WAIT_SECONDS:-45}"

info() { printf '\n[i] %s\n' "$*"; }
ok()   { printf '[OK] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
fail() { printf '\n[失败] %s\n' "$*" >&2; exit 1; }

confirm_yes() {
	if [ "${MTPROXY_ASSUME_YES:-0}" = 1 ]; then
		return 0
	fi
	printf '%s' "$1"
	REPLY=""
	read -r REPLY || true
	case "$REPLY" in
		n|N|no|NO) return 1 ;;
	esac
	return 0
}

confirm_no() {
	# 破坏性/未验证操作：只有明确输入 y 才算同意，回车默认为否。
	printf '%s' "$1"
	REPLY=""
	read -r REPLY || true
	case "$REPLY" in
		y|Y|yes|YES) return 0 ;;
	esac
	return 1
}

OLD_SERVICE_RUNNING=0
ROLLBACK_NEEDED=0

save_old() {
	if [ -e "$1" ]; then
		cp -p "$1" "$2" || fail "备份旧文件 $1 失败。"
	fi
}

restore_old() {
	if [ -e "$1" ]; then
		cp -p "$1" "$2" || warn "恢复 $2 失败，请手动检查。"
	else
		rm -f "$2" 2>/dev/null || warn "清理 $2 失败，请手动检查。"
	fi
}

rollback_install() {
	[ "$ROLLBACK_NEEDED" = 1 ] || return 0
	ROLLBACK_NEEDED=0
	warn "安装未完成，正在恢复旧文件和旧服务..."
	rc-service mtproxy stop >/dev/null 2>&1 || true
	restore_old "$WORKDIR/old/mtproto-proxy" "$BIN"
	restore_old "$WORKDIR/old/run.sh" "$RUNSH"
	restore_old "$WORKDIR/old/init" "$INITS"
	restore_old "$WORKDIR/old/conf" "$CONF"
	restore_old "$WORKDIR/old/logrotate" "$LOGROT"
	if [ "$OLD_SERVICE_RUNNING" = 1 ]; then
		if rc-service mtproxy start >/dev/null 2>&1; then
			ok "旧 mtproxy 服务已恢复。"
		else
			warn "旧 mtproxy 服务未能自动恢复，请手动执行 rc-service mtproxy start 并检查 $LOG。"
		fi
	fi
}

case "$WAIT_SECONDS" in
	''|*[!0-9]*) WAIT_SECONDS=45 ;;
esac
if [ "$WAIT_SECONDS" -lt 1 ]; then
	WAIT_SECONDS=45
fi

usage() {
	cat <<'EOF'
用法：sh install.sh
      MTPROXY_PORT=8443 sh install.sh

一键在 Alpine Linux（OpenRC）上安装并启动 MTProxy，不使用 Docker。
会询问客户端端口，并输出 tg:// 链接和终端二维码。
以 root 运行；普通用户会自动通过 doas 提权（不使用 sudo）。

环境变量（都可不填）：
  MTPROXY_PORT          客户端端口；设置后不再询问
  MTPROXY_INTERNAL_IP   网卡 IP；为空时自动探测
  MTPROXY_EXTERNAL_IP   公网 IP；为空时自动探测
  MTPROXY_STATS_PORT    本机 stats 端口，默认 2398
  MTPROXY_WAIT_SECONDS  启动后等待 stats 的秒数，默认 45
  MTPROXY_ASSUME_YES=1  非交互确认；同时须设置 PORT / INTERNAL_IP / EXTERNAL_IP
  MTPROXY_ALLOW_UNTESTED_ALPINE=1  允许在 3.22-3.25 之外的 Alpine 上尝试
EOF
}

case "${1:-}" in
	-h|--help) usage; exit 0 ;;
esac

# ---------------------------------------------------------------------------
# 0. 基本检查
# ---------------------------------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
	if [ "${MTPROXY_ELEVATED:-0}" = 1 ]; then
		fail "已经通过 doas 重执行，但当前仍不是 root（uid=$(id -u)）。"
	fi
	if ! command -v doas >/dev/null 2>&1; then
		fail "当前用户 $(id -un)（uid=$(id -u)）不是 root，且未安装 doas。请直接以 root 登录（su -），或先 apk add doas 并配置 /etc/doas.conf。本脚本不使用 sudo。"
	fi
	info "当前用户 $(id -un)（uid=$(id -u)）不是 root，改用 doas 自动提权重新执行……"
	# OpenDoas 默认会清空环境，因此把安装配置显式通过 env 传给 root 子进程。
	exec doas env \
		MTPROXY_ELEVATED=1 \
		MTPROXY_ASSUME_YES="${MTPROXY_ASSUME_YES:-}" \
		MTPROXY_ALLOW_UNTESTED_ALPINE="${MTPROXY_ALLOW_UNTESTED_ALPINE:-}" \
		MTPROXY_PORT="${MTPROXY_PORT:-}" \
		MTPROXY_STATS_PORT="${MTPROXY_STATS_PORT:-}" \
		MTPROXY_WAIT_SECONDS="${MTPROXY_WAIT_SECONDS:-}" \
		MTPROXY_INTERNAL_IP="${MTPROXY_INTERNAL_IP:-}" \
		MTPROXY_EXTERNAL_IP="${MTPROXY_EXTERNAL_IP:-}" \
		MTPROXY_COMMIT="${MTPROXY_COMMIT:-}" \
		MTPROXY_UPSTREAM_URL="${MTPROXY_UPSTREAM_URL:-}" \
		/bin/sh "$0" "$@"
fi

if [ ! -t 0 ] && [ "${MTPROXY_ASSUME_YES:-0}" != 1 ]; then
	fail "当前 stdin 不是终端（非交互运行）。为避免把空输入当成默认同意，请从终端执行；无人值守请设 MTPROXY_ASSUME_YES=1 并同时设置 MTPROXY_PORT、MTPROXY_INTERNAL_IP、MTPROXY_EXTERNAL_IP。"
fi

[ -r /etc/alpine-release ] || fail "此脚本只支持 Alpine Linux（找不到 /etc/alpine-release）。"
ALPINE_VERSION=$(tr -d '\r\n' < /etc/alpine-release)
ALPINE_MM=$(printf '%s' "$ALPINE_VERSION" | sed -n 's/^\([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1.\2/p')
[ -n "$ALPINE_MM" ] || ALPINE_MM=unknown
ok "Alpine $ALPINE_VERSION"

case "$ALPINE_MM" in
	3.22|3.23|3.24|3.25)
		ok "Alpine $ALPINE_MM 在已测试支持范围内"
		;;
	*)
		warn "Alpine $ALPINE_VERSION 不在已测试范围（3.22-3.25）：软件包名称、编译器或 apk 命令可能有变化，脚本会尝试但无法保证成功。"
		if [ "${MTPROXY_ALLOW_UNTESTED_ALPINE:-0}" = 1 ]; then
			warn "已设置 MTPROXY_ALLOW_UNTESTED_ALPINE=1，继续尝试。"
		elif [ "${MTPROXY_ASSUME_YES:-0}" = 1 ]; then
			fail "非交互模式在未测试的 Alpine 上需要设置 MTPROXY_ALLOW_UNTESTED_ALPINE=1。"
		elif confirm_no "仍要在此未验证的 Alpine 版本上继续吗？[y/N] "; then
			warn "继续尝试未验证版本……"
		else
			echo "已取消。请使用 Alpine 3.22-3.25，或升级到已测试版本。"
			exit 0
		fi
		;;
esac

case "$(uname -m)" in
	x86_64|amd64) ;;
	*) fail "当前架构 $(uname -m) 不受支持：上游 MTProxy 的 Makefile 硬编码了 x86 的 -march=core2 -mpclmul -mssse3，本脚本只支持 x86_64。" ;;
esac
ok "架构 x86_64"

if ! command -v rc-service >/dev/null 2>&1 || ! command -v rc-update >/dev/null 2>&1; then
	fail "找不到 rc-service / rc-update：当前系统不是 OpenRC（Alpine 默认是 OpenRC，请确认）。"
fi

SCRIPT_DIR=$(unset CDPATH; cd -- "$(dirname -- "$0")" && pwd) || fail "无法定位脚本所在目录。"
if [ ! -r "$SCRIPT_DIR/patches/randr_compat.patch" ] || [ ! -r "$SCRIPT_DIR/openrc/etc/init.d/mtproxy" ]; then
	fail "请在 mtproxy-alpine 仓库根目录执行本脚本：git clone $REPO_URL /opt/mtproxy-src && sh /opt/mtproxy-src/install.sh"
fi

# ---------------------------------------------------------------------------
# 1. 依赖
# ---------------------------------------------------------------------------
info "检查并安装依赖（apk）..."
WORLD_BEFORE=$(mktemp /tmp/mtproxy-world.XXXXXX) || fail "无法创建临时文件。"
if [ -f /etc/apk/world ]; then
	cp /etc/apk/world "$WORLD_BEFORE" || fail "无法读取 /etc/apk/world。"
fi
if ! apk add --no-cache git curl ca-certificates patch make gcc musl-dev linux-headers openssl-dev zlib-dev iproute2 logrotate >/dev/null 2>&1; then
	rm -f "$WORLD_BEFORE"
	fail "apk 安装依赖失败。请检查：/etc/apk/repositories、DNS、网络、磁盘空间（可手动执行 apk add git curl ca-certificates patch make gcc musl-dev linux-headers openssl-dev zlib-dev iproute2 logrotate 看报错）。"
fi
ok "编译/运行依赖已就绪"

# 终端二维码工具是可选项：装不上就后面只打印链接
if ! apk add --no-cache libqrencode-tools >/dev/null 2>&1; then
	warn "libqrencode-tools 安装失败，最后将跳过终端二维码（链接仍会打印）。"
fi

# 记录本次 install.sh 新加入 /etc/apk/world 的软件包。uninstall.sh 只卸载
# 这份清单里的包；之前就已安装的软件包不会被自动列入。
NEW_MANIFEST="$WORLD_BEFORE.new"
if [ -f /etc/apk/world ]; then
	{
		if [ -f "$MANIFEST" ]; then
			cat "$MANIFEST"
		fi
		grep -Fxvf "$WORLD_BEFORE" /etc/apk/world 2>/dev/null || true
	} | sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' | sort -u > "$NEW_MANIFEST" || {
		rm -f "$WORLD_BEFORE" "$NEW_MANIFEST"
		fail "无法生成软件包清单 $MANIFEST。"
	}
	mkdir -p "$STATE" || fail "无法创建状态目录 $STATE。"
	chmod 700 "$STATE" 2>/dev/null || true
	mv -f "$NEW_MANIFEST" "$MANIFEST" || fail "无法写入软件包清单 $MANIFEST。"
	chmod 600 "$MANIFEST" 2>/dev/null || true
fi
rm -f "$WORLD_BEFORE"

# ---------------------------------------------------------------------------
# 2. 已有安装的信息（用于默认值和备份）
# ---------------------------------------------------------------------------
OLD_PORT=""
OLD_WORKERS=""
OLD_SECRET=""
OLD_TAG=""
OLD_EXTERNAL_IP=""
OLD_INTERNAL_IP=""
OLD_STATS_PORT=""
CONF_EXISTED=0

conf_get() {
	[ -f "$CONF" ] || return 0
	sed -n "s/^$1=//p" "$CONF" | tail -n 1
}

if [ -f "$CONF" ]; then
	CONF_EXISTED=1
	OLD_PORT=$(conf_get HTTP_PORT)
	OLD_WORKERS=$(conf_get WORKERS)
	OLD_SECRET=$(conf_get SECRET)
	OLD_TAG=$(conf_get TAG)
	OLD_EXTERNAL_IP=$(conf_get EXTERNAL_IP)
	OLD_INTERNAL_IP=$(conf_get INTERNAL_IP)
	OLD_STATS_PORT=$(conf_get STATISTICS_PORT)
	info "检测到已有配置：$CONF（当前 HTTP_PORT=$OLD_PORT）"
	if ! confirm_yes '继续将备份旧配置并重新安装/更新，是否继续？[Y/n] '; then
		echo "已取消。"
		exit 0
	fi
fi

OLD_SERVICE_RUNNING=0
if [ -f "$INITS" ] && rc-service mtproxy status >/dev/null 2>&1; then
	OLD_SERVICE_RUNNING=1
fi

# ---------------------------------------------------------------------------
# 3. 端口：询问 + 校验 + 占用处理
# ---------------------------------------------------------------------------
port_in_use() {
	ss -ltn 2>/dev/null | awk -v p="$1" '
		{ n = split($4, a, ":"); if (a[n] == p) found = 1 }
		END { exit(found ? 0 : 1) }'
}

port_owner() {
	ss -ltnp 2>/dev/null | awk -v p="$1" '
		{ n = split($4, a, ":"); if (a[n] == p) print }'
}

suggest_free_port() {
	for p in 8443 2053 2083 2087 2096 8880 19821 9443; do
		if ! port_in_use "$p"; then
			echo "$p"
			return 0
		fi
	done
	echo 8443
}

DEFAULT_PORT="${MTPROXY_PORT:-${OLD_PORT:-}}"
[ -n "$DEFAULT_PORT" ] || DEFAULT_PORT=$(suggest_free_port)

PORT=""
while :; do
	if [ -n "${MTPROXY_PORT:-}" ] && [ -z "$PORT" ]; then
		CANDIDATE="$MTPROXY_PORT"
	else
		if [ "${MTPROXY_ASSUME_YES:-0}" = 1 ]; then
			fail "非交互模式（MTPROXY_ASSUME_YES=1）必须设置 MTPROXY_PORT。"
		fi
		printf '\n请输入 MTProxy 客户端端口（1-65535，直接回车用 %s）: ' "$DEFAULT_PORT"
		CANDIDATE=""
		read -r CANDIDATE || true
		[ -n "$CANDIDATE" ] || CANDIDATE="$DEFAULT_PORT"
	fi

	case "$CANDIDATE" in
		''|*[!0-9]*)
			warn "端口必须是纯数字，请重新输入。"
			[ -n "${MTPROXY_PORT:-}" ] && fail "MTPROXY_PORT=$MTPROXY_PORT 不是数字。"
			continue ;;
	esac
	if [ "$CANDIDATE" -lt 1 ] || [ "$CANDIDATE" -gt 65535 ]; then
		warn "端口必须在 1-65535 之间，请重新输入。"
		[ -n "${MTPROXY_PORT:-}" ] && fail "MTPROXY_PORT=$MTPROXY_PORT 超出范围。"
		continue
	fi
	if port_in_use "$CANDIDATE"; then
		if [ "$OLD_SERVICE_RUNNING" = 1 ] && [ "$CANDIDATE" = "$OLD_PORT" ]; then
			ok "端口 $CANDIDATE 目前由旧的 mtproxy 使用，构建完成后会停旧服务并复用。"
		else
			warn "端口 $CANDIDATE 已被占用，占用者（ss -ltnp）："
			port_owner "$CANDIDATE" >&2 || true
			warn "请换一个端口（例如 $DEFAULT_PORT，直接回车会用默认值）。"
			[ -n "${MTPROXY_PORT:-}" ] && fail "MTPROXY_PORT=$MTPROXY_PORT 已被占用。"
			continue
		fi
	fi
	PORT="$CANDIDATE"
	break
done
ok "客户端端口: $PORT"

STATS_PORT="${MTPROXY_STATS_PORT:-${OLD_STATS_PORT:-2398}}"
case "$STATS_PORT" in ''|*[!0-9]*) STATS_PORT=2398 ;; esac
if [ "$STATS_PORT" -lt 1 ] || [ "$STATS_PORT" -gt 65535 ]; then
	warn "MTPROXY_STATS_PORT 无效，改用 2398。"
	STATS_PORT=2398
fi
STATS_IN_USE=0
if port_in_use "$STATS_PORT"; then
	STATS_IN_USE=1
	if [ "$OLD_SERVICE_RUNNING" = 1 ] && [ "$STATS_PORT" = "$OLD_STATS_PORT" ]; then
		STATS_IN_USE=0
	fi
fi
if [ "$STATS_IN_USE" = 1 ] || [ "$STATS_PORT" = "$PORT" ]; then
	NEW_STATS="$STATS_PORT"
	if [ "$NEW_STATS" = "$PORT" ]; then
		NEW_STATS=$((NEW_STATS + 1))
	fi
	while port_in_use "$NEW_STATS" || [ "$NEW_STATS" = "$PORT" ]; do
		NEW_STATS=$((NEW_STATS + 1))
		if [ "$NEW_STATS" -gt 65535 ]; then
			NEW_STATS=1024
		fi
	done
	warn "统计端口 $STATS_PORT 被占用或与客户端端口冲突，改用 $NEW_STATS（仅本机）。"
	STATS_PORT="$NEW_STATS"
fi

# ---------------------------------------------------------------------------
# 4. 外网 IP / 内网 IP
# ---------------------------------------------------------------------------
is_ipv4() {
	printf '%s\n' "$1" | awk -F. '
		NF != 4 { exit 1 }
		{
			for (i = 1; i <= 4; i++)
				if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1
		}
		{ exit 0 }'
}

detect_internal_ip() {
	ip -4 route get 1.1.1.1 2>/dev/null | awk '
		{ for (i = 1; i < NF; i++) if ($i == "src") { print $(i + 1); exit } }'
}

detect_external_ip() {
	for url in https://api.ipify.org https://ifconfig.me/ip https://ip.sb https://digitalresistance.dog/myIp; do
		v=$(curl -4 -fsS --connect-timeout 5 --max-time 10 "$url" 2>/dev/null | tr -d '\r' | head -n 1)
		if is_ipv4 "$v"; then
			printf '%s\n' "$v"
			return 0
		fi
	done
	return 1
}

INTERNAL_IP="${MTPROXY_INTERNAL_IP:-${OLD_INTERNAL_IP:-$(detect_internal_ip || true)}}"
EXTERNAL_IP="${MTPROXY_EXTERNAL_IP:-${OLD_EXTERNAL_IP:-$(detect_external_ip || true)}}"

if [ -n "$INTERNAL_IP" ] && [ -n "$EXTERNAL_IP" ] && is_ipv4 "$INTERNAL_IP" && is_ipv4 "$EXTERNAL_IP"; then
	printf '\n探测到 INTERNAL_IP=%s  EXTERNAL_IP=%s\n' "$INTERNAL_IP" "$EXTERNAL_IP"
	if ! confirm_yes '是否使用这两个 IP？[Y/n] '; then
		INTERNAL_IP=""
		EXTERNAL_IP=""
	fi
else
	warn "未能自动确定 IP（内网探测=${INTERNAL_IP:-无}，公网探测=${EXTERNAL_IP:-无}）。"
	INTERNAL_IP=""
	EXTERNAL_IP=""
fi

if ! is_ipv4 "${INTERNAL_IP:-}"; then
	if [ "${MTPROXY_ASSUME_YES:-0}" = 1 ]; then
		fail "无法自动确定有效的 INTERNAL_IP；非交互模式请设置 MTPROXY_INTERNAL_IP（可用 ip -4 addr show scope global 查看）。"
	fi
	while :; do
		printf '\n请输入 INTERNAL_IP（运行 ip -4 addr show scope global 看到的网卡地址）: '
		read -r INTERNAL_IP || true
		is_ipv4 "${INTERNAL_IP:-}" && break
		warn "不是有效的 IPv4 地址，请重新输入。"
	done
fi
if ! is_ipv4 "${EXTERNAL_IP:-}"; then
	if [ "${MTPROXY_ASSUME_YES:-0}" = 1 ]; then
		fail "无法自动确定有效的 EXTERNAL_IP；非交互模式请设置 MTPROXY_EXTERNAL_IP（云控制台的公网 IPv4）。"
	fi
	while :; do
		printf '\n请输入 EXTERNAL_IP（云控制台看到的公网 IPv4）: '
		read -r EXTERNAL_IP || true
		is_ipv4 "${EXTERNAL_IP:-}" && break
		warn "不是有效的 IPv4 地址，请重新输入。"
	done
fi

# ---------------------------------------------------------------------------
# 5. 必须能访问 Telegram（下载 proxy-multi.conf / proxy-secret）
# ---------------------------------------------------------------------------
info "检查到 Telegram 的出网连接..."
if ! curl -fsS --connect-timeout 10 --max-time 30 -o /dev/null https://core.telegram.org/getProxyConfig; then
	fail "无法访问 https://core.telegram.org/getProxyConfig。请检查服务器能否出网（DNS、防火墙、代理），可手动 curl -v 看一下；同时检查 date 时间是否正确。"
fi
if ! curl -fsS --connect-timeout 10 --max-time 30 -o /dev/null https://core.telegram.org/getProxySecret; then
	fail "无法访问 https://core.telegram.org/getProxySecret，请检查出网。"
fi
ok "能访问 core.telegram.org"

# ---------------------------------------------------------------------------
# 6. 编译固定 commit 的 mtproxy
# ---------------------------------------------------------------------------
WORKDIR=$(mktemp -d /tmp/mtproxy-install.XXXXXX) || fail "无法在 /tmp 创建临时目录。"
cleanup() {
	rollback_install
	rm -rf "$WORKDIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

info "克隆 TelegramMessenger/MTProxy 并编译（commit $MTPROXY_COMMIT）..."
if ! git clone --quiet "$MTPROXY_GIT" "$WORKDIR/MTProxy"; then
	fail "git clone $MTPROXY_GIT 失败：请检查到 GitHub 的网络/DNS。"
fi
if ! git -C "$WORKDIR/MTProxy" checkout --quiet --detach "$MTPROXY_COMMIT"; then
	fail "无法 checkout 到 commit $MTPROXY_COMMIT（上游历史可能被改写或 commit 写错）。"
fi

for P in randr_compat.patch gcc15_connect_cast.patch; do
	if ! (cd "$WORKDIR/MTProxy" && patch -p0 --batch --forward -i "$SCRIPT_DIR/patches/$P"); then
		fail "应用补丁 $P 失败。请确认是 fork 自带的 patches 目录，且上游 MTProxy 源码没有变（当前固定 commit $MTPROXY_COMMIT）。"
	fi
done

JOBS=$(nproc 2>/dev/null || echo 2)
info "make -j$JOBS ..."
if ! (cd "$WORKDIR/MTProxy" && make -j"$JOBS" >"$WORKDIR/build.log" 2>&1); then
	tail -n 40 "$WORKDIR/build.log" >&2 || true
	cp "$WORKDIR/build.log" /tmp/mtproxy-build.log 2>/dev/null || true
	fail "编译失败，完整日志已保存到 /tmp/mtproxy-build.log。"
fi
[ -x "$WORKDIR/MTProxy/objs/bin/mtproto-proxy" ] || fail "编译结束但没有找到 objs/bin/mtproto-proxy。"
ok "mtproto-proxy 编译完成"

# ---------------------------------------------------------------------------
# 7. 安装文件、备份并生成配置
# ---------------------------------------------------------------------------
info "安装 mtproto-proxy 和 OpenRC 文件..."
mkdir -p "$WORKDIR/old" || fail "无法创建回滚备份目录。"
save_old "$BIN" "$WORKDIR/old/mtproto-proxy"
save_old "$RUNSH" "$WORKDIR/old/run.sh"
save_old "$INITS" "$WORKDIR/old/init"
save_old "$CONF" "$WORKDIR/old/conf"
save_old "$LOGROT" "$WORKDIR/old/logrotate"

if [ "$CONF_EXISTED" = 1 ]; then
	BACKUP="$CONF.bak.$(date +%Y%m%d-%H%M%S)"
	cp -p "$CONF" "$BACKUP" || fail "备份旧配置失败：$BACKUP"
	ok "旧配置已备份到 $BACKUP"
fi

if [ -f "$INITS" ] || [ -f "$CONF" ] || [ "$OLD_SERVICE_RUNNING" = 1 ]; then
	info "停止旧 mtproxy 服务..."
	rc-service mtproxy stop >/dev/null 2>&1 || true
	sleep 1
fi
ROLLBACK_NEEDED=1

install -D -m 0755 "$WORKDIR/MTProxy/objs/bin/mtproto-proxy" "$BIN" || fail "安装 $BIN 失败。"
[ -x "$BIN" ] || fail "$BIN 不可执行。"
install -D -m 0755 "$SCRIPT_DIR/openrc/opt/mtproxy/run.sh" "$RUNSH" || fail "安装 run.sh 失败。"
install -D -m 0755 "$SCRIPT_DIR/openrc/etc/init.d/mtproxy" "$INITS" || fail "安装 init 脚本失败。"
install -D -m 0644 "$SCRIPT_DIR/openrc/etc/logrotate.d/mtproxy" "$LOGROT" || warn "安装 logrotate 规则失败，已忽略。"
install -D -m 0644 "$SCRIPT_DIR/openrc/etc/conf.d/mtproxy" "$CONF" || fail "安装 conf.d 失败。"

WORKERS="${OLD_WORKERS:-2}"
case "$WORKERS" in
	''|*[!0-9]*) WORKERS=2 ;;
esac
SECRET="${OLD_SECRET:-}"
TAG="${OLD_TAG:-}"

if ! cat > "$CONF" <<EOF
# /etc/conf.d/mtproxy -- generated by install.sh (OpenRC).
# /etc/init.d/mtproxy exports these variables to run.sh.
HTTP_PORT=$PORT
STATISTICS_PORT=$STATS_PORT
WORKERS=$WORKERS
SECRET=$SECRET
TAG=$TAG
EXTERNAL_IP=$EXTERNAL_IP
INTERNAL_IP=$INTERNAL_IP
RUN_USER=nobody
MT_RESPAWN_DELAY=2
MT_RESPAWN_MAX=0
MT_RESPAWN_PERIOD=60
EOF
then
	fail "写入 $CONF 失败（检查磁盘是否已满）。"
fi
chmod 600 "$CONF" || true

# ---------------------------------------------------------------------------
# 8. 启动、等待 stats、给错误日志
# ---------------------------------------------------------------------------
info "启动 mtproxy..."
if ! rc-service mtproxy start; then
	warn "rc-service mtproxy start 返回失败。最近日志："
	tail -n 50 "$LOG" 2>/dev/null >&2 || true
	fail "MTProxy 启动失败。请查看 $LOG，常见原因：端口 $PORT 被占用、EXTERNAL_IP/INTERNAL_IP 填错、出网受限。"
fi

STATS_URL="http://127.0.0.1:$STATS_PORT/stats"
waited=0
while [ "$waited" -lt "$WAIT_SECONDS" ]; do
	if curl -fsS --max-time 2 "$STATS_URL" -o "$WORKDIR/stats" 2>/dev/null && grep -q '^version' "$WORKDIR/stats"; then
		break
	fi
	sleep 1
	waited=$((waited + 1))
done
if [ "$waited" -ge "$WAIT_SECONDS" ]; then
	warn "等了 ${WAIT_SECONDS}s，$STATS_URL 还是连不上。 rc-service mtproxy status："
	rc-service mtproxy status >&2 2>&1 || true
	warn "最近日志（$LOG）："
	tail -n 60 "$LOG" 2>/dev/null >&2 || true
	fail "MTProxy 没有正常运行。按上面的日志定位；若看到 'Address already in use' 说明选的端口又被别的进程占用，请重新运行本脚本换端口。"
fi
ok "stats 端点已就绪：$STATS_URL"
ROLLBACK_NEEDED=0
if ! rc-update add mtproxy default >/dev/null 2>&1; then
	warn "rc-update add mtproxy default 失败，开机自启可能没设置。"
fi

ready=$(awk -F '\t' '$1 == "total_ready_targets" { print $2 }' "$WORKDIR/stats" 2>/dev/null || true)
if [ -z "$ready" ] || [ "$ready" = 0 ]; then
	warn "提示：total_ready_targets 当前为 0（部分网络环境如 CI 中即使代理可用也可能为 0）。请用 Telegram 实际连接验证；若连不上，再检查出网/DNS。"
fi

# ---------------------------------------------------------------------------
# 9. 取出链接并展示（含二维码）
# ---------------------------------------------------------------------------
TG_LINK=$(grep -Eo 'tg://proxy\?[^[:space:]]+' "$LOG" 2>/dev/null | tail -n 1 || true)
TME_LINK=$(grep -Eo 'https://t\.me/proxy\?[^[:space:]]+' "$LOG" 2>/dev/null | tail -n 1 || true)

if [ -z "$TG_LINK" ] && [ -s "$STATE/secret" ]; then
	S=$(cut -d, -f1 "$STATE/secret")
	TG_LINK="tg://proxy?server=$EXTERNAL_IP&port=$PORT&secret=$S"
	TME_LINK="https://t.me/proxy?server=$EXTERNAL_IP&port=$PORT&secret=$S"
fi
if [ -z "$TG_LINK" ]; then
	warn "没有在 $LOG 找到 tg:// 链接；secret 在 $STATE/secret，端口 $PORT，公网 IP $EXTERNAL_IP。"
fi

printf '\n============================================================\n'
printf ' MTProxy 安装完成，已启动（OpenRC 服务名: mtproxy）\n'
printf ' 客户端端口: %s\n' "$PORT"
printf ' 统计端口:   %s（仅本机）\n' "$STATS_PORT"
printf ' EXTERNAL_IP: %s   INTERNAL_IP: %s\n' "$EXTERNAL_IP" "$INTERNAL_IP"
printf -- '------------------------------------------------------------\n'
printf ' tg:// 链接:\n  %s\n' "$TG_LINK"
printf ' t.me 链接:\n  %s\n' "$TME_LINK"
printf -- '------------------------------------------------------------\n'

if command -v qrencode >/dev/null 2>&1 && [ -n "${TME_LINK:-}" ]; then
	printf ' 扫码（手机 Telegram 扫一扫）：\n'
	qrencode -t ANSIUTF8 "$TME_LINK" || warn "二维码生成失败，请手动复制上面的链接。"
else
	warn "未安装 qrencode（libqrencode-tools），请手动复制上面的链接。"
fi

printf -- '------------------------------------------------------------\n'
printf ' 请确认云安全组/防火墙已放行 入方向 TCP %s\n' "$PORT"
printf ' 查看状态: rc-service mtproxy status\n'
printf ' 看日志:   tail -n 30 %s\n' "$LOG"
printf ' 看统计:   curl -fsS %s | head\n' "$STATS_URL"
printf '============================================================\n'
