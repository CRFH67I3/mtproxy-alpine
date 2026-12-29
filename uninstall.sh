#!/bin/sh
# mtproxy-alpine 一键卸载脚本（Alpine Linux + OpenRC）
#
# 用法：sh uninstall.sh            交互确认
#       sh uninstall.sh --yes      跳过所有确认（包括共享软件包提示，请谨慎）
#
# 行为：
#   - 停止并禁用 mtproxy，删除 mtproto-proxy / run.sh / 配置 / 状态 / 日志 / 临时文件
#   - 只卸载 install.sh 记录的、由安装器新加入 /etc/apk/world 的软件包
#   - 软件包如果还被其他已安装包依赖，会列出依赖者、解释风险并询问（默认不卸载）
#   - 老版本安装没有清单时，对候选软件包逐个询问（默认不卸载）

set -u

CONF=/etc/conf.d/mtproxy
INITS=/etc/init.d/mtproxy
BIN=/opt/mtproxy/mtproto-proxy
RUNSH=/opt/mtproxy/run.sh
STATE=/var/lib/mtproxy
LOG=/var/log/mtproxy.log
LOGROT=/etc/logrotate.d/mtproxy
MANIFEST="$STATE/installer-packages"

# 旧版 install.sh 没有记录安装清单时的候选列表；只用来询问，不会未经确认就删。
FALLBACK_PKGS="git curl ca-certificates patch make gcc musl-dev linux-headers openssl-dev zlib-dev iproute2 logrotate libqrencode-tools"

ASSUME_YES="${MTPROXY_ASSUME_YES:-0}"

info() { printf '\n[i] %s\n' "$*"; }
ok()   { printf '[OK] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
fail() { printf '\n[失败] %s\n' "$*" >&2; exit 1; }

usage() {
	cat <<'EOF'
用法：sh uninstall.sh [--yes]

一键卸载 MTProxy（Alpine + OpenRC），删除安装的文件、服务、日志和日志轮转配置，
并尝试卸载由 install.sh 记录的依赖软件包。
以 root 运行；普通用户会自动通过 doas 提权（不使用 sudo）。

  -y, --yes   跳过所有确认提示（包括共享软件包；请确认你知道自己在做什么）
  -h, --help  显示本帮助

默认行为：对还被其它已安装软件包依赖的软件包，会说明原因并询问，默认不卸载。
环境变量 MTPROXY_ASSUME_YES=1 等同于 --yes。
EOF
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		-y|--yes) ASSUME_YES=1 ;;
		-h|--help) usage; exit 0 ;;
		*) usage >&2; fail "未知参数：$1" ;;
	esac
	shift
done

confirm_yes() {
	# 交互确认，默认 NO；ASSUME_YES（--yes）时全部同意。
	[ "$ASSUME_YES" = 1 ] && return 0
	printf '%s' "$1"
	REPLY=""
	read -r REPLY || true
	case "$REPLY" in
		y|Y|yes|YES) return 0 ;;
		*) return 1 ;;
	esac
}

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
	if [ "$ASSUME_YES" = 1 ]; then
		exec doas env MTPROXY_ELEVATED=1 MTPROXY_ASSUME_YES=1 /bin/sh "$0" --yes
	else
		exec doas env MTPROXY_ELEVATED=1 MTPROXY_ASSUME_YES=0 /bin/sh "$0"
	fi
fi
[ -r /etc/alpine-release ] || fail "此脚本只支持 Alpine Linux（找不到 /etc/alpine-release）。"
command -v apk >/dev/null 2>&1 || fail "找不到 apk，无法继续。"
command -v rc-service >/dev/null 2>&1 || fail "找不到 rc-service：当前系统不是 OpenRC。"

# 源码目录：当前脚本所在仓库和默认克隆路径（都必须是符合本仓库结构的目录）。
SCRIPT_DIR=$(unset CDPATH; cd -- "$(dirname -- "$0")" && pwd 2>/dev/null) || SCRIPT_DIR=""
SOURCE_DIRS=""
add_source_dir() {
	[ -n "$1" ] || return 0
	[ -d "$1" ] || return 0
	[ -f "$1/install.sh" ] || return 0
	[ -f "$1/uninstall.sh" ] || return 0
	[ -f "$1/patches/randr_compat.patch" ] || return 0
	case " $SOURCE_DIRS " in
		*" $1 "*) return 0 ;;
	esac
	SOURCE_DIRS="$SOURCE_DIRS $1"
}
add_source_dir "$SCRIPT_DIR"
add_source_dir /opt/mtproxy-src

# 在删除任何文件之前，先把安装器记录的软件包清单读入内存。
HAVE_MANIFEST=0
PACKAGE_CANDIDATES=""
if [ -f "$MANIFEST" ]; then
	HAVE_MANIFEST=1
	PACKAGE_CANDIDATES=$(sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' "$MANIFEST" | tr '\n' ' ')
elif [ -e "$BIN" ] || [ -e "$INITS" ] || [ -e "$CONF" ]; then
	PACKAGE_CANDIDATES="$FALLBACK_PKGS"
fi

INSTALLED_CANDIDATES=""
for p in $PACKAGE_CANDIDATES; do
	if apk info -e "$p" >/dev/null 2>&1; then
		INSTALLED_CANDIDATES="$INSTALLED_CANDIDATES $p"
	fi
done

# ---------------------------------------------------------------------------
# 1. 汇总并确认
# ---------------------------------------------------------------------------
printf '\n===== MTProxy 一键卸载 =====\n'
printf '将停止并删除 mtproxy 服务，并删除：\n'
printf '  %s\n' "$INITS" "$CONF" "$STATE" "$BIN" "$RUNSH" "$LOGROT" "$LOG*"
printf '  /opt/mtproxy（整个目录）、/run/mtproxy.pid\n'

if [ -n "$SOURCE_DIRS" ]; then
	for d in $SOURCE_DIRS; do
		printf '  源码目录（含 .git）: %s\n' "$d"
	done
fi
if [ -e /tmp/MTProxy ] || [ -e /tmp/mtproxy-build.log ]; then
	printf '  /tmp/MTProxy、/tmp/mtproxy-build.log、/tmp/mtproxy-install/.* 等临时编译残留\n'
fi
if [ "$HAVE_MANIFEST" = 1 ]; then
	printf '\n由安装器记录的候选软件包（已安装的）：%s\n' "${INSTALLED_CANDIDATES:- 无}"
else
	printf '\n未找到安装器软件包清单（%s）：可能是旧版安装或手动安装。\n' "$MANIFEST"
	printf '旧版候选软件包（已安装的）：%s\n' "${INSTALLED_CANDIDATES:- 无}"
fi
printf '软件包只会从系统中移除上面列出的候选，不会碰其他软件包。\n'

if ! confirm_yes '确定卸载 MTProxy 吗？配置和 secret 会被永久删除。[y/N] '; then
	echo "已取消，未做任何修改。"
	exit 0
fi

# ---------------------------------------------------------------------------
# 2. 停服务、取消自启
# ---------------------------------------------------------------------------
info "停止并禁用 mtproxy 服务..."
rc-service mtproxy stop >/dev/null 2>&1 || true
rc-update del mtproxy default >/dev/null 2>&1 || true
sleep 1

# ---------------------------------------------------------------------------
# 3. 删除 MTProxy 自己的文件
# ---------------------------------------------------------------------------
remove_path() {
	[ -e "$1" ] || [ -L "$1" ] || return 0
	if rm -rf "$1"; then
		ok "已删除 $1"
	else
		warn "删除失败：$1（请手动处理）"
	fi
}

info "删除 MTProxy 文件..."
for f in "$INITS" "$CONF" "$CONF".bak.* "$STATE" "$LOGROT" "$LOG" "$LOG".*; do
	remove_path "$f"
done
remove_path "$RUNSH"
remove_path "$BIN"
remove_path /opt/mtproxy
remove_path /run/mtproxy.pid

for f in /tmp/MTProxy /tmp/mtproxy-build.log /tmp/mtproxy-install.* /tmp/mtproxy-world.*; do
	remove_path "$f"
done

# ---------------------------------------------------------------------------
# 4. 软件包：只碰安装器清单里的；共享的逐个询问
# ---------------------------------------------------------------------------
# apk-tools 3.x 新增了 --legacy-info；Alpine 3.22 及更早的 apk-tools 2.x
# 不认识该选项，要退回 apk --quiet info --rdepends（两者输出同样是一行一个包）。
APK_INFO_LEGACY=0
if apk --legacy-info --version >/dev/null 2>&1; then
	APK_INFO_LEGACY=1
fi

apk_rdeps() {
	if [ "$APK_INFO_LEGACY" = 1 ]; then
		apk --legacy-info --quiet info --rdepends "$1" 2>/dev/null
	else
		apk --quiet info --rdepends "$1" 2>/dev/null
	fi | sed -e '/^[[:space:]]*$/d' -e '/ is required by:$/d' -e '/^WARNING:/d'
}

if [ -z "$INSTALLED_CANDIDATES" ]; then
	info "没有属于 MTProxy 安装器清单的、仍在安装的候选软件包。"
else
	info "处理 MTProxy 依赖软件包..."
	REMOVE_PKGS=""
	KEPT_PKGS=""

	for pkg in $INSTALLED_CANDIDATES; do
		RDEPS=$(apk_rdeps "$pkg")
		OTHER=""
		for d in $RDEPS; do
			is_candidate=0
			for c in $PACKAGE_CANDIDATES; do
				case "$d" in
					"$c"|"$c"-*) is_candidate=1; break ;;
				esac
			done
			if [ "$is_candidate" = 0 ]; then
				OTHER="$OTHER $d"
			fi
		done

		if [ "$HAVE_MANIFEST" = 0 ]; then
			printf '\n[无法确认] %s 已安装，但没有安装器清单，无法判断它是不是由 MTProxy 装上的。\n' "$pkg"
			if [ -n "$OTHER" ]; then
				printf '  它还被以下软件包依赖：\n'
				for od in $OTHER; do printf '    %s\n' "$od"; done
				printf '  卸载它可能使这些程序缺少依赖。\n'
			fi
			printf '  如果它原本就是你为其它程序安装的，请选择不卸载。\n'
			if confirm_yes "仍要卸载 $pkg 吗？[y/N] "; then
				REMOVE_PKGS="$REMOVE_PKGS $pkg"
			else
				KEPT_PKGS="$KEPT_PKGS $pkg"
			fi
			continue
		fi

		if [ -n "$OTHER" ]; then
			printf '\n[共享软件] %s 还被以下非 MTProxy 待卸载的已安装软件包依赖：\n' "$pkg"
			for od in $OTHER; do printf '    %s\n' "$od"; done
			printf '  卸载它可能让这些程序缺少依赖、功能失效，甚至无法运行。\n'
			if confirm_yes "仍要卸载 $pkg 吗？[y/N] "; then
				REMOVE_PKGS="$REMOVE_PKGS $pkg"
			else
				KEPT_PKGS="$KEPT_PKGS $pkg"
			fi
		else
			REMOVE_PKGS="$REMOVE_PKGS $pkg"
		fi
	done

	# 安全闭包：如果某个待卸载包被“保留”的已安装包依赖（例如用户对共享包
	# 选了 No），就不能只删它。不断收缩 REMOVE_PKGS 直到稳定。
	CHANGED=1
	while [ "$CHANGED" = 1 ]; do
		CHANGED=0
		NEW_REMOVE=""
		for pkg in $REMOVE_PKGS; do
			BLOCKED=""
			for d in $(apk_rdeps "$pkg"); do
				is_removed=0
				for r in $REMOVE_PKGS; do
					case "$d" in
						"$r"|"$r"-*) is_removed=1; break ;;
					esac
				done
				if [ "$is_removed" = 0 ]; then
					BLOCKED="$BLOCKED $d"
				fi
			done
			if [ -n "$BLOCKED" ]; then
				warn "$pkg 仍被已安装包依赖，取消卸载并保留：$BLOCKED"
				KEPT_PKGS="$KEPT_PKGS $pkg"
				CHANGED=1
			else
				NEW_REMOVE="$NEW_REMOVE $pkg"
			fi
		done
		REMOVE_PKGS="$NEW_REMOVE"
	done

	if [ -n "$REMOVE_PKGS" ]; then
		info "卸载软件包：$REMOVE_PKGS"
		# shellcheck disable=SC2086  # intentional: one word per package name
		if apk del $REMOVE_PKGS; then
			ok "软件包已卸载。"
		else
			warn "apk del 失败，可能有软件包未卸载。可手动执行：apk del $REMOVE_PKGS"
		fi
	else
		info "没有选择卸载任何软件包。"
	fi

	if [ -n "$KEPT_PKGS" ]; then
		printf '\n以下软件包已保留（被其它程序使用或你选择保留）：%s\n' "$KEPT_PKGS"
		printf '如需手动卸载：apk del%s\n' "$KEPT_PKGS"
	fi
fi

# ---------------------------------------------------------------------------
# 5. 最后删除源码目录（uninstall.sh 自身也在其中）
# ---------------------------------------------------------------------------
for d in $SOURCE_DIRS; do
	remove_path "$d"
done

printf '\n============================================================\n'
printf ' MTProxy 已卸载。\n'
printf ' 提示：apk 只识别软件包级别的依赖，无法知道手工编译的程序；\n'
printf ' 如果保留的软件包之后不再需要，可用上面的 apk del 命令手动清理。\n'
printf '============================================================\n'
