# MTProxy-alpine

[English](README.md) | [简体中文](README.zh-CN.md)

> **On an Alpine host and not using Docker?** Skip the Docker quick reference
> below and see the [one-click installer](#one-click-install-alpine-host-openrc).

Telegram Messenger MTProto zero-configuration proxy server.

The Telegram Messenger MTProto proxy is a zero-configuration container
that automatically sets up a proxy server that speaks Telegram's native MTProto.

## Quick reference

Build the image from this fork first (see [Building the image](#building-the-image)), then start it:

```sh
docker build -t mtproxy-alpine:latest .
docker run -d -p443:443 --name=mtproto-proxy --restart=always -v mtproxy-config:/data mtproxy-alpine:latest
```

The container's log output (`docker logs mtproto-proxy`) will contain the links to paste into the Telegram app:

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

The secret will persist across container upgrades in a volume.
It is a mandatory configuration parameter: if not provided, it will be generated automatically at container start.
You may change container's port:

`docker run -d -p445:445 -e HTTP_PORT=445 --name=mtproto-proxy --restart=always -v mtproxy-config:/data mtproxy-alpine:latest`

Please note that the proxy gets the Telegram core IP addresses at the start of the container.
We try to keep the changes to a minimum, but you should restart the container about once a day, just in case.

## Custom configuration

If you need to specify a custom secret (say, if you are deploying multiple proxies with DNS load-balancing), you may pass the SECRET environment variable as 16 bytes in lower-case hexadecimals:

`docker run -d -p443:443 -v mtproxy-config:/data -e SECRET=00baadf00d15abad1deaa51cbaadcafe mtproxy-alpine:latest`

The proxy may be configured to accept up to 16 different secrets.
You may specify them explicitly as comma-separated hex strings in the
`SECRET` environment variable, or you may let the container generate
the secrets automatically using the `SECRET_COUNT` variable to limit
the number of generated secrets.

`docker run -d -p443:443 -v mtproxy-config:/data -e SECRET=935ddceb2f6bbbb78363b224099f75c8,2084c7e58d8213296a3206da70356c81 mtproxy-alpine:latest`
`docker run -d -p443:443 -v mtproxy-config:/data -e SECRET_COUNT=4 mtproxy-alpine:latest`

A custom advertisement tag may be provided using the TAG environment variable:
`docker run -d -p443:443 -v mtproxy-config:/data -e TAG=3f40462915a3e6026a4d790127b95ded mtproxy-alpine:latest`
Please note that the tag is not persistent: you'll have to provide it as an environment variable every time you run an MTProto proxy container.

`RUN_USER` (default `nobody`) is the user `mtproto-proxy` drops to after opening its sockets.

A single worker process is expected to handle tens of thousands of clients on a modern CPU.
For best performance we artificially limit the proxy to 60000 connections per core and run two workers by default.
If you have many clients, be sure to adjust the WORKERS variable:

`docker run -d -p443:443 -v mtproxy-config:/data -e WORKERS=16 mtproxy-alpine:latest`

## Monitoring

The MTProto proxy server exports internal statistics as tab-separated
values over the http://localhost:2398/stats endpoint. Please note that
this endpoint is available only from localhost: depending on your
configuration, you may need to collect the statistics with docker
exec mtproto-proxy curl http://localhost:2398/stats.

- `total_ready_targets`: number of Telegram core servers the proxy will try to connect to.
- `total_declared_targets`: number of Telegram core servers the proxy is actually connected to.
  Should be equal to total_ready_targets.
- `total_special_connections`: number of inbound client connections
- `total_max_special_connections`: the upper limit on inbound connections.
  Is equal to 60000 multiplied by worker count.

## One-click install (Alpine host, OpenRC)

On an Alpine x86_64 host:

```sh
git clone https://github.com/CRFH67I3/mtproxy-alpine.git /opt/mtproxy-src
sh /opt/mtproxy-src/install.sh
```

The script checks the current user first. As root it runs directly; as a normal
user it automatically re-executes itself through `doas` (Alpine's recommended
sudo replacement) and passes the `MTPROXY_*` settings through. It never uses
sudo. If `doas` is not installed or configured it exits with instructions; the
script does not install `doas` or edit `/etc/doas.conf`.

Tested on Alpine 3.22-3.25 (x86_64). On any other Alpine release the installer
warns and asks to confirm; for unattended use set
`MTPROXY_ALLOW_UNTESTED_ALPINE=1` to allow an untested release. The uninstaller
also handles the apk-tools 2.x reverse-dependency query used by older releases.
CI also exercises `alpine:edge` with that override; edge is a rolling target, so
the installer deliberately keeps the warning for it.

The script checks the environment, asks for the MTProxy client port, installs
the build dependencies, builds the pinned MTProxy commit, installs and starts
the OpenRC service, then prints the `tg://` link and a terminal QR code.
Problems such as a busy port, unreachable Telegram, a failed build or a failed
service start are reported with a specific message. You can set
`MTPROXY_PORT=8443 sh install.sh` to skip the port question.

It also auto-detects `INTERNAL_IP` (the NIC address, from `ip -4 route get
1.1.1.1`) and `EXTERNAL_IP` (public IPv4, via ipify/ifconfig.me/ip.sb fallback
endpoints), then asks you to confirm them; if detection fails, it prompts for
manual input. Override them with `MTPROXY_INTERNAL_IP=...` and
`MTPROXY_EXTERNAL_IP=...`.

For unattended installs set `MTPROXY_ASSUME_YES=1` together with
`MTPROXY_PORT`, `MTPROXY_INTERNAL_IP` and `MTPROXY_EXTERNAL_IP`.

To uninstall:

```sh
sh /opt/mtproxy-src/uninstall.sh
```

The uninstaller stops and removes the service, files, state, logs and the
installer's package manifest. It only removes packages recorded by `install.sh`;
if another installed package still depends on one, it lists those dependents
and asks before removing it (default: keep). `--yes` skips all prompts.

### Manual install (optional)

If you prefer not to use the one-click script, [openrc/](openrc/README.md)
documents the manual steps with the OpenRC service files. Alpine uses OpenRC
rather than systemd, so the systemd unit in the upstream README does not apply here.

## Building the image

The Dockerfile is based on Alpine 3.25 (OpenSSL 3.5) and builds
`TelegramMessenger/MTProxy` at the commit pinned by `ARG MTPROXY_REF`
(currently `96cfd2faeeb6f0c98a79b5d2c5f1dc94fdff3806`). Two patches are applied:

- `patches/randr_compat.patch` - musl compatibility: the glibc-only
  `<execinfo.h>`/`backtrace()` and `drand48_r()` family
- `patches/gcc15_connect_cast.patch` - the `struct sockaddr *` casts GCC 15
  needs for the two `connect()` calls

```sh
docker build -t mtproxy-alpine:latest .
```

To upgrade MTProxy, change `MTPROXY_REF` to a newer upstream commit, rebuild
and re-test (the patches may need a refresh). The upstream Makefile hardcodes
x86-only flags (`-march=core2 -mpclmul -mssse3`), so this build targets x86_64.

## License

The original mtproxy-alpine code is MIT-licensed (see [LICENSE](LICENSE)).
The patches include third-party code under GPL-2.0-or-later /
LGPL-2.1-or-later; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and
[LICENSES/](LICENSES/).
