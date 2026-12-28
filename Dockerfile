FROM alpine:3.25 AS build

# Build Telegram MTProxy at a pinned commit (actively maintained upstream).
# Bump MTPROXY_REF deliberately after re-testing the patches against the new tree.
# randr_compat.patch fixes two musl-only gaps in that source:
#   - glibc-only <execinfo.h>/backtrace
#   - glibc-only drand48_r() and friends
ARG MTPROXY_REF=96cfd2faeeb6f0c98a79b5d2c5f1dc94fdff3806

COPY ./patches /mtproxy/patches

RUN apk add --no-cache --virtual .build-deps \
      git patch make gcc musl-dev linux-headers openssl-dev zlib-dev \
    && git clone https://github.com/TelegramMessenger/MTProxy.git /mtproxy/sources \
    && git -C /mtproxy/sources checkout --detach "${MTPROXY_REF}" \
    && cd /mtproxy/sources \
    && patch -p0 -i /mtproxy/patches/randr_compat.patch \
    && patch -p0 -i /mtproxy/patches/gcc15_connect_cast.patch \
    && make -j"$(nproc)" \
    && install -D -m 0755 objs/bin/mtproto-proxy /mtproxy/mtproto-proxy

FROM alpine:3.25
LABEL org.opencontainers.image.source="https://github.com/CRFH67I3/mtproxy-alpine" \
      org.opencontainers.image.description="Telegram Messenger MTProto proxy on Alpine 3.25 (fork of abogatikov/mtproxy-alpine)" \
      maintainer="CRFH67I3"

ENV HTTP_PORT=443
ENV STATISTICS_PORT=2398

# OpenSSL 3 from Alpine 3.25: libcrypto3 / libssl3 (replaces the old libcrypto1.0 hack).
RUN apk add --no-cache curl ca-certificates libcrypto3 zlib

WORKDIR /mtproxy

COPY --from=build /mtproxy/mtproto-proxy .
COPY ./bin/mtproxy.sh /bin/mtproxy.sh
RUN chmod 0755 /bin/mtproxy.sh

VOLUME /data

ENTRYPOINT ["/bin/mtproxy.sh"]
CMD [ \
  "--slaves", "2", \
  "--max-special-connections", "60000", \
  "--allow-skip-dh", \
  "--http-stats" \
]
