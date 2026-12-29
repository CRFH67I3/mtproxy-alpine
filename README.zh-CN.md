# MTProxy-alpine

[English](README.md) | [简体中文](README.zh-CN.md)

> **就在 Alpine 主机上、不用 Docker？** 可以跳过下面的 Docker 快速开始，直接看
> [一键安装](#一键安装alpine-主机openrc不使用-docker)。

Telegram Messenger MTProto 零配置代理服务器。

Telegram Messenger MTProto 代理是一个零配置容器，可自动搭建支持 Telegram 原生 MTProto 的代理服务器。

## 快速参考

先从此 fork 构建镜像（见[构建镜像](#构建镜像)），然后启动：

```sh
docker build -t mtproxy-alpine:latest .
docker run -d -p443:443 --name=mtproto-proxy --restart=always -v mtproxy-config:/data mtproxy-alpine:latest
```

容器日志（`docker logs mtproto-proxy`）中会给出可直接粘贴到 Telegram 应用的链接：

```
 ####
 #### Telegram Proxy
 ####

 [+] No secret passed. Will generate 1 random ones.
 [+] Using the detected external IP: 1.2.3.4.
 [+] Using the detected internal IP: 4.3.2.1.
 [*] Final configuration:
 [*]   Secret 1: 91eeab7366ad6a9e60358c45aa3ad989
 [*]   tg:// link for secret 1 auto configuration: tg://proxy?server=1.2.3.4&port=443&secret=91eeab7366ad6a9e60358c45aa3ad989
 [*]   t.me link for secret 1: https://t.me/proxy?server=1.2.3.4&port=443&secret=91eeab7366ad6a9e60358c45aa3ad989
 [*]   Tag: no tag
 [*]   External IP: 1.2.3.4
 [*]   Make sure to fix the links in case you run the proxy on a different port.
```

密钥会通过数据卷在容器升级后保留。
这是必填的配置参数：如果不提供，容器启动时会自动生成。
你也可以修改容器端口：

`docker run -d -p445:445 -e HTTP_PORT=445 --name=mtproto-proxy --restart=always -v mtproxy-config:/data mtproxy-alpine:latest`

请注意，代理会在容器启动时获取 Telegram 核心服务器的 IP 地址。
我们会尽量保持这些地址稳定，但为以防万一，建议大约每天重启一次容器。

## 自定义配置

如果你需要指定自定义密钥（例如使用 DNS 负载均衡部署多个代理），可以通过 `SECRET` 环境变量传入 16 字节的小写十六进制字符串：

`docker run -d -p443:443 -v mtproxy-config:/data -e SECRET=00baadf00d15abad1deaa51cbaadcafe mtproxy-alpine:latest`

代理最多可配置接受 16 个不同的密钥。
你可以在 `SECRET` 环境变量中用逗号分隔的十六进制字符串显式指定这些密钥，也可以让容器通过 `SECRET_COUNT` 变量自动生成指定数量的密钥。

`docker run -d -p443:443 -v mtproxy-config:/data -e SECRET=935ddceb2f6bbbb78363b224099f75c8,2084c7e58d8213296a3206da70356c81 mtproxy-alpine:latest`
`docker run -d -p443:443 -v mtproxy-config:/data -e SECRET_COUNT=4 mtproxy-alpine:latest`

可以使用 `TAG` 环境变量提供自定义广告标签：
`docker run -d -p443:443 -v mtproxy-config:/data -e TAG=3f40462915a3e6026a4d790127b95ded mtproxy-alpine:latest`
请注意，标签不会持久化：每次运行 MTProto 代理容器时，你都需要以环境变量形式提供它。

`RUN_USER`（默认 `nobody`）是 `mtproto-proxy` 在打开套接字后降权切换到的用户。

在现代 CPU 上，单个 worker 进程预计可处理数万个客户端。
为获得最佳性能，我们将每核心连接数人为限制为 60000，并默认运行两个 worker。
如果客户端很多，请记得调整 `WORKERS` 变量：

`docker run -d -p443:443 -v mtproxy-config:/data -e WORKERS=16 mtproxy-alpine:latest`

## 监控

MTProto 代理服务器通过 `http://localhost:2398/stats` 端点以制表符分隔值导出内部统计数据。
请注意，该端点仅可从 localhost 访问：取决于你的配置，你可能需要用
`docker exec mtproto-proxy curl http://localhost:2398/stats` 来收集统计数据。

- `total_ready_targets`：代理将尝试连接的 Telegram 核心服务器数量。
- `total_declared_targets`：代理实际已连接的 Telegram 核心服务器数量。应等于 `total_ready_targets`。
- `total_special_connections`：入站客户端连接数
- `total_max_special_connections`：入站连接上限，等于 60000 乘以 worker 数量。

## 一键安装（Alpine 主机，OpenRC，不使用 Docker）

在 Alpine x86_64 主机上运行：

```sh
git clone https://github.com/CRFH67I3/mtproxy-alpine.git /opt/mtproxy-src
sh /opt/mtproxy-src/install.sh
```

脚本会先判断当前用户：是 root 就直接运行；是普通用户则自动通过 `doas`
（Alpine 推荐的 sudo 替代工具）重新执行，并把 `MTPROXY_*` 配置传过去。
脚本不使用 sudo；若没有安装或配置 `doas`，会退出并给出提示。脚本不会自动安装
`doas` 或修改 `/etc/doas.conf`。

已在 Alpine 3.22–3.25（x86_64）上测试。其它 Alpine 版本会给出警告并要求确认；
非交互使用请设置 `MTPROXY_ALLOW_UNTESTED_ALPINE=1` 才允许在未测试版本上尝试。
卸载脚本也兼容旧发行版所用的 apk-tools 2.x 反向依赖查询。
CI 也使用该开关在 `alpine:edge` 上跑过安装/卸载端到端测试；但 edge 是滚动版本，
安装器仍会对它保留“未测试版本”警告。

脚本会检查环境并询问 MTProxy 客户端端口，安装依赖、编译固定 commit 的 MTProxy、
安装并启动 OpenRC 服务，最后输出 `tg://` 链接和终端二维码。端口被占用、无法访问
Telegram、编译失败或服务启动失败等情况会给出对应的提示。也可以用
`MTPROXY_PORT=8443 sh install.sh` 跳过端口询问。

脚本还会自动探测 `INTERNAL_IP`（网卡地址，来自 `ip -4 route get 1.1.1.1`）和
`EXTERNAL_IP`（公网 IPv4，会依次尝试 ipify、ifconfig.me、ip.sb 等接口），然后
让你确认；探测失败会提示手动输入。也可用 `MTPROXY_INTERNAL_IP=...` 和
`MTPROXY_EXTERNAL_IP=...` 手动指定。

无人值守安装请同时设置 `MTPROXY_ASSUME_YES=1`、`MTPROXY_PORT`、
`MTPROXY_INTERNAL_IP` 和 `MTPROXY_EXTERNAL_IP`。

卸载：

```sh
sh /opt/mtproxy-src/uninstall.sh
```

卸载脚本会停止并删除 mtproxy 服务、文件、状态、日志和安装器记录的软件包清单。
它只卸载 `install.sh` 记录的软件包；如果某个软件包还被其它已安装软件包依赖，
会列出依赖者、说明原因并询问（默认保留）。`--yes` 跳过所有确认。

### 手动安装（可选）

如果不想用一键脚本，[openrc/](openrc/README.md) 里有使用 OpenRC 文件手动安装的
步骤。Alpine 使用 OpenRC 而不是 systemd，因此上游 README 中的 systemd 单元在此不适用。

## 构建镜像

Dockerfile 基于 Alpine 3.25（OpenSSL 3.5），构建由 `ARG MTPROXY_REF` 固定的
`TelegramMessenger/MTProxy` 提交（当前为 `96cfd2faeeb6f0c98a79b5d2c5f1dc94fdff3806`）。
构建时应用两个补丁：

- `patches/randr_compat.patch` - musl 兼容性：glibc 独有的
  `<execinfo.h>`/`backtrace()` 和 `drand48_r()` 系列函数
- `patches/gcc15_connect_cast.patch` - GCC 15 对两处 `connect()` 调用所需的
  `struct sockaddr *` 强制类型转换

```sh
docker build -t mtproxy-alpine:latest .
```

要升级 MTProxy，请把 `MTPROXY_REF` 改为更新的上游提交，重新构建并重新测试
（补丁可能需要刷新）。上游 Makefile 硬编码了仅适用于 x86 的编译选项
（`-march=core2 -mpclmul -mssse3`），因此此构建面向 x86_64。

## 许可证

原 mtproxy-alpine 代码使用 MIT 许可证（见 [LICENSE](LICENSE)）。
补丁包含 GPL-2.0-or-later / LGPL-2.1-or-later 的第三方代码；
见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [LICENSES/](LICENSES/)。
