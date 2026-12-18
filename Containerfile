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
        pkgconf-pkg-config cmake diffutils findutils which python3 \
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

# NVIDIA CUDA toolkit: nvcc compiles the CUDA filters' kernels at build time and
# cuda.h provides the driver API. The GPU driver is a runtime dependency and is
# not part of this image. CUDA_VERSION uses dotted form (e.g. 13.5) and is
# mapped to NVIDIA's package suffix (13-5).
ARG CUDA_VERSION=13.5
RUN set -eux; \
    cuda_pkg="$(echo "$CUDA_VERSION" | tr '.' '-')"; \
    rpm --import https://developer.download.nvidia.com/compute/cuda/repos/rhel10/x86_64/CDF6BA43.pub; \
    curl -fsSL https://developer.download.nvidia.com/compute/cuda/repos/rhel10/x86_64/cuda-rhel10.repo \
        -o /etc/yum.repos.d/cuda-rhel10.repo; \
    dnf -y install \
        cuda-nvcc-"$cuda_pkg" \
        cuda-cudart-devel-"$cuda_pkg" \
        cuda-driver-devel-"$cuda_pkg"; \
    ln -sfn "$(ls -d /usr/local/cuda-* | sort -V | tail -n1)" /usr/local/cuda; \
    dnf clean all; \
    rm -rf /var/cache/dnf /var/cache/libdnf5

ENV CUDA_HOME=/usr/local/cuda \
    PATH=/usr/local/cuda/bin:$PATH

# ffnvcodec headers for NVENC/NVDEC/CUVID (the driver libraries are loaded at
# runtime by FFmpeg's ffnvcodec dynamic loader).
ARG NV_CODEC_HEADERS_REF=n13.1.15.0
RUN set -eux; \
    git clone --depth 1 --branch "$NV_CODEC_HEADERS_REF" \
        https://github.com/FFmpeg/nv-codec-headers /usr/local/src/nv-codec-headers; \
    make -C /usr/local/src/nv-codec-headers install PREFIX=/usr/local; \
    rm -rf /usr/local/src/nv-codec-headers

# Vulkan headers/loader and the glslang GLSL->SPIR-V compiler used by the
# Vulkan filters.
ARG VULKAN_VERSION=vulkan-sdk-1.4.370.0
RUN set -eux; \
    src=/usr/local/src; \
    git clone --depth 1 --branch "$VULKAN_VERSION" https://github.com/KhronosGroup/Vulkan-Headers "$src/Vulkan-Headers"; \
    git clone --depth 1 --branch "$VULKAN_VERSION" https://github.com/KhronosGroup/Vulkan-Loader "$src/Vulkan-Loader"; \
    git clone --depth 1 --branch "$VULKAN_VERSION" https://github.com/KhronosGroup/SPIRV-Headers "$src/SPIRV-Headers"; \
    git clone --depth 1 --branch "$VULKAN_VERSION" https://github.com/KhronosGroup/glslang "$src/glslang"; \
    cmake -S "$src/Vulkan-Headers" -B "$src/Vulkan-Headers/build" \
        -DCMAKE_INSTALL_PREFIX=/usr/local -DCMAKE_BUILD_TYPE=Release; \
    cmake --build "$src/Vulkan-Headers/build" --parallel "$(nproc)"; \
    cmake --install "$src/Vulkan-Headers/build"; \
    cmake -S "$src/SPIRV-Headers" -B "$src/SPIRV-Headers/build" \
        -DCMAKE_INSTALL_PREFIX=/usr/local -DSPIRV_HEADERS_SKIP_EXAMPLES=ON; \
    cmake --build "$src/SPIRV-Headers/build" --parallel "$(nproc)"; \
    cmake --install "$src/SPIRV-Headers/build"; \
    cmake -S "$src/Vulkan-Loader" -B "$src/Vulkan-Loader/build" \
        -DCMAKE_INSTALL_PREFIX=/usr/local -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH=/usr/local -DBUILD_TESTS=OFF -DUPDATE_DEPS=OFF \
        -DBUILD_WSI_XLIB_SUPPORT=OFF -DBUILD_WSI_XCB_SUPPORT=OFF \
        -DBUILD_WSI_WAYLAND_SUPPORT=OFF -DBUILD_WSI_DISPLAY_SUPPORT=OFF; \
    cmake --build "$src/Vulkan-Loader/build" --parallel "$(nproc)"; \
    cmake --install "$src/Vulkan-Loader/build"; \
    cmake -S "$src/glslang" -B "$src/glslang/build" \
        -DCMAKE_INSTALL_PREFIX=/usr/local -DCMAKE_BUILD_TYPE=Release \
        -DENABLE_OPT=OFF -DBUILD_SHARED_LIBS=OFF -DGLSLANG_TESTS=OFF; \
    cmake --build "$src/glslang/build" --parallel "$(nproc)"; \
    cmake --install "$src/glslang/build"; \
    rm -rf "$src/Vulkan-Headers" "$src/Vulkan-Loader" "$src/SPIRV-Headers" "$src/glslang"; \
    glslangValidator --version

COPY build-ffmpeg.sh /usr/local/bin/build-ffmpeg
RUN chmod 0755 /usr/local/bin/build-ffmpeg

# /build keeps the source trees and object files (mount it to make rebuilds
# incremental), /output receives the finished binaries.
VOLUME ["/build", "/output"]
WORKDIR /build

ENTRYPOINT ["/usr/local/bin/build-ffmpeg"]
CMD []
