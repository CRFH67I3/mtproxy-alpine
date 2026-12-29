# Running MTProxy on Alpine with OpenRC (without Docker)

The Docker image's entrypoint (`bin/mtproxy.sh`) generates or reads a secret,
downloads `proxy-multi.conf` / `proxy-secret` from Telegram, then `exec`s
`mtproto-proxy` in the foreground. Docker's `--restart=always` keeps it alive.

On an Alpine host without Docker, the same thing is done by an OpenRC service.
These files are a ready-to-use OpenRC setup.

The one-click installer in the repository root (`install.sh`) automates all
of the steps below: run `sh /opt/mtproxy-src/install.sh`. As root it runs
directly; as a normal user it re-executes itself through `doas` automatically
(no sudo is used). To uninstall, run `sh /opt/mtproxy-src/uninstall.sh`.

| install to | from this directory |
| --- | --- |
| `/etc/init.d/mtproxy` | `etc/init.d/mtproxy` |
| `/etc/conf.d/mtproxy` | `etc/conf.d/mtproxy` |
| `/opt/mtproxy/run.sh` | `opt/mtproxy/run.sh` |
| `/etc/logrotate.d/mtproxy` | `etc/logrotate.d/mtproxy` (optional) |

The service keeps its state (secret, `proxy-multi.conf`, `proxy-secret`) in
`/var/lib/mtproxy/` — the non-Docker equivalent of the image's `/data` volume.

## Install

The `mtproto-proxy` binary is expected at `/opt/mtproxy/mtproto-proxy`.
Build it the same way as the Dockerfile does (Alpine 3.25, OpenSSL 3.5,
`TelegramMessenger/MTProxy` at the commit pinned by `MTPROXY_REF` in the
top-level Dockerfile):

```sh
apk add --no-cache git patch make gcc musl-dev linux-headers openssl-dev zlib-dev
git clone https://github.com/TelegramMessenger/MTProxy.git /tmp/MTProxy
cd /tmp/MTProxy
git checkout --detach 96cfd2faeeb6f0c98a79b5d2c5f1dc94fdff3806
patch -p0 -i /opt/mtproxy-src/patches/randr_compat.patch
patch -p0 -i /opt/mtproxy-src/patches/gcc15_connect_cast.patch
make -j"$(nproc)"
install -D -m 0755 objs/bin/mtproto-proxy /opt/mtproxy/mtproto-proxy
```

`randr_compat.patch` supplies the two musl compatibility pieces the upstream
source assumes from glibc: `<execinfo.h>`/`backtrace()` and `drand48_r()`.
`gcc15_connect_cast.patch` adds the `struct sockaddr *` casts that GCC 15
(Alpine 3.25) requires for the two `connect()` calls.
The same steps are used by the top-level Dockerfile and the CI workflow.

Then, from this `openrc/` directory:

```sh
apk add --no-cache curl ca-certificates

install -D -m 0755 opt/mtproxy/run.sh /opt/mtproxy/run.sh
install -D -m 0755 etc/init.d/mtproxy /etc/init.d/mtproxy
install -D -m 0644 etc/conf.d/mtproxy /etc/conf.d/mtproxy
```

Edit `/etc/conf.d/mtproxy`:

- `HTTP_PORT=443` — port Telegram clients connect to
- `STATISTICS_PORT=2398` — local-only stats port (`http://127.0.0.1:2398/stats`)
- `WORKERS=2`, `SECRET` (leave empty: a secret is generated on first start and
  saved in `/var/lib/mtproxy/secret`), and optional `TAG`
- `RUN_USER=nobody` — user `mtproto-proxy` drops to after opening its sockets

Enable autostart and start it:

```sh
rc-update add mtproxy default
rc-service mtproxy start
rc-service mtproxy status
```

The `tg://proxy?...` links are in `/var/log/mtproxy.log`:

```sh
grep 'tg://' /var/log/mtproxy.log
curl -s http://127.0.0.1:2398/stats | head
```

## Daily config refresh

The proxy reads `proxy-multi.conf` only at startup, and the README recommends a
restart about once a day. With Alpine's busybox crond:

```sh
echo '0 4 * * * /sbin/rc-service mtproxy restart >/dev/null 2>&1' >> /etc/crontabs/root
rc-update add crond default
rc-service crond start
```

`rc-service mtproxy restart` runs `run.sh` again, which downloads a fresh
`proxy-multi.conf` / `proxy-secret` before starting the proxy.

## How it works

`/etc/init.d/mtproxy` is an OpenRC service script (`#!/sbin/openrc-run`).
It uses `supervisor="supervise-daemon"` with `respawn_max=0` (unlimited) and a
2 second `respawn_delay`, so the process is restarted when it exits — the
`--restart=always` equivalent. It `need`s `net` (the first start downloads the
config and looks up the external IP).

`/opt/mtproxy/run.sh` is a rewrite of `bin/mtproxy.sh`: it generates/reuses the
secret, downloads `proxy-multi.conf` and `proxy-secret`, then **`exec`s
`mtproto-proxy` in the foreground** (supervise-daemon cannot follow a process
that forks). Its arguments match the image's CMD and ENTRYPOINT:

```
--slaves 2 --max-special-connections 60000 --allow-skip-dh --http-stats
--port 2398 --http-ports 443 --aes-pwd ... --user nobody
--nat-info <internal>:<external> -S <secret> <proxy-multi.conf>
```

## Log rotation

`supervise-daemon` writes stdout and stderr to `/var/log/mtproxy.log`, which
grows without bound otherwise. Install the supplied logrotate rule:

```sh
apk add --no-cache logrotate
install -D -m 0644 etc/logrotate.d/mtproxy /etc/logrotate.d/mtproxy
```

Alpine's `logrotate` package ships a daily periodic job
(`/etc/periodic/daily/logrotate`); make sure `crond` is running. If you removed
that job, schedule `/usr/sbin/logrotate /etc/logrotate.conf` yourself.

## Note on the original bin/mtproxy.sh

The Docker entrypoint `bin/mtproxy.sh` also ends in `exec`, but it hardcodes
`/data`, `/mtproxy` and `/bin/mtproxy.sh` and does not read `/etc/conf.d/mtproxy`.
It reads Docker-style environment variables and drops to `RUN_USER` (default
`nobody`). Use the OpenRC `run.sh` above for native installs.
