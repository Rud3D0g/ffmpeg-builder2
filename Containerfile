# FFmpeg builder image, based on Red Hat UBI 10 (the freely redistributable
# Red Hat Enterprise Linux 10 base).
FROM registry.access.redhat.com/ubi10/ubi@sha256:0463e3a64140e20eab2b70d6b62906fad53dc09e093db243349ae8e3b81ac88d

LABEL org.opencontainers.image.title="ffmpeg-builder" \
      org.opencontainers.image.description="Builds FFmpeg from source on Red Hat UBI 10" \
      org.opencontainers.image.base.name="registry.access.redhat.com/ubi10/ubi@sha256:0463e3a64140e20eab2b70d6b62906fad53dc09e093db243349ae8e3b81ac88d"

ARG NASM_VERSION=2.16.03
ARG NASM_URL=https://www.nasm.us/pub/nasm/releasebuilds/${NASM_VERSION}/nasm-${NASM_VERSION}.tar.xz
ARG NASM_SHA256=1412a1c760bbd05db026b6c0d1657affd6631cd0a63cddb6f73cc6d4aa616148

# Toolchain and libraries. nasm is not shipped in the UBI 10 repos, so it is
# built from source below (FFmpeg uses it for x86 assembly optimizations).
RUN dnf -y install \
        gcc gcc-c++ make git \
        tar xz bzip2 gzip \
        pkgconf-pkg-config cmake diffutils findutils which \
        zlib-ng-compat-devel \
        freetype-devel fontconfig-devel \
    && dnf clean all \
    && rm -rf /var/cache/dnf /var/cache/libdnf5

RUN set -eux; \
    mkdir -p /usr/local/src; \
    cd /usr/local/src; \
    curl -fsSL "$NASM_URL" -o nasm.tar.xz; \
    echo "$NASM_SHA256  nasm.tar.xz" | sha256sum -c -; \
    tar -xf nasm.tar.xz; \
    cd "nasm-$NASM_VERSION"; \
    ./configure --prefix=/usr/local; \
    make -j"$(nproc)"; \
    make install; \
    cd /; \
    rm -rf /usr/local/src/nasm*; \
    nasm -v

COPY build-ffmpeg.sh /usr/local/bin/build-ffmpeg
RUN chmod 0755 /usr/local/bin/build-ffmpeg

# /build keeps the source trees and object files (mount it to make rebuilds
# incremental), /output receives the finished binaries.
VOLUME ["/build", "/output"]
WORKDIR /build

ENTRYPOINT ["/usr/local/bin/build-ffmpeg"]
CMD []
