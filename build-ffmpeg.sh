#!/usr/bin/env bash
# Fetch FFmpeg (and optional codec libraries) from source and build it.
# Everything can be overridden through environment variables, see README.md.
set -euo pipefail

# Logs go to stderr so that functions returning values on stdout stay clean.
log() { printf '\n==> %s\n' "$*" >&2; }

# ---------------------------------------------------------------------------
# Configuration (override with `podman run -e VAR=value ...`)
# ---------------------------------------------------------------------------
FFMPEG_REPO="${FFMPEG_REPO:-https://git.ffmpeg.org/ffmpeg.git}"
FFMPEG_REF="${FFMPEG_REF:-master}"
FFMPEG_TARBALL_URL="${FFMPEG_TARBALL_URL:-}"
FFMPEG_SOURCE_DIR="${FFMPEG_SOURCE_DIR:-}"

X264_REPO="${X264_REPO:-https://code.videolan.org/videolan/x264.git}"
X264_REF="${X264_REF:-stable}"
X265_REPO="${X265_REPO:-https://bitbucket.org/multicoreware/x265_git.git}"
X265_REF="${X265_REF:-master}"

OPUS_URL="${OPUS_URL:-https://downloads.xiph.org/releases/opus/opus-1.4.tar.gz}"
OPUS_SHA256="${OPUS_SHA256:-c9b32b4253be5ae63d1ff16eea06b94b5f0f2951b7a02aceef58e3a3ce49c51f}"
LAME_URL="${LAME_URL:-https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz}"
LAME_SHA256="${LAME_SHA256:-ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e}"
VORBIS_URL="${VORBIS_URL:-https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.gz}"
VORBIS_SHA256="${VORBIS_SHA256:-0e982409a9c3fc82ee06e08205b1355e5c6aa4c36bca58146ef399621b0ce5ab}"
OGG_URL="${OGG_URL:-https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.gz}"
OGG_SHA256="${OGG_SHA256:-0eb4b4b9420a0f51db142ba3f9c64b333f826532dc0f48c6410ae51f4799b664}"
GSM_URL="${GSM_URL:-https://www.quut.com/gsm/gsm-1.0.22.tar.gz}"
GSM_SHA256="${GSM_SHA256:-f0072e91f6bb85a878b2f6dbf4a0b7c850c4deb8049d554c65340b3bf69df0ac}"

WITH_X264="${WITH_X264:-1}"
WITH_X265="${WITH_X265:-1}"
WITH_ZLIB="${WITH_ZLIB:-1}"
WITH_FREETYPE="${WITH_FREETYPE:-1}"
WITH_HARFBUZZ="${WITH_HARFBUZZ:-1}"
WITH_FONTCONFIG="${WITH_FONTCONFIG:-1}"
WITH_OPUS="${WITH_OPUS:-1}"
WITH_MP3LAME="${WITH_MP3LAME:-1}"
WITH_VORBIS="${WITH_VORBIS:-1}"
WITH_GSM="${WITH_GSM:-1}"
WITH_VULKAN="${WITH_VULKAN:-1}"
WITH_CUDA="${WITH_CUDA:-1}"
WITH_NVENC="${WITH_NVENC:-1}"
WITH_NVDEC="${WITH_NVDEC:-1}"
WITH_CUVID="${WITH_CUVID:-1}"
WITH_CUDA_FILTERS="${WITH_CUDA_FILTERS:-1}"

BUILD_ROOT="${BUILD_ROOT:-/build}"
OUTPUT_DIR="${OUTPUT_DIR:-/output}"
PREFIX="${PREFIX:-/usr/local}"
JOBS="${JOBS:-$(nproc)}"
FFMPEG_CONFIGURE_EXTRA="${FFMPEG_CONFIGURE_EXTRA:-}"
CUDA_HOME="${CUDA_HOME:-/usr/local/cuda}"

export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/lib64/pkgconfig:${PKG_CONFIG_PATH:-}"

mkdir -p "$BUILD_ROOT" "$OUTPUT_DIR"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
# fetch_git <repo> <ref> <dir>
# Works for branches, tags and commit ids; reuses an existing checkout.
fetch_git() {
    local repo="$1" ref="$2" dir="$3"

    if [[ -d "$dir/.git" ]]; then
        log "Updating $dir ($ref)"
        git -C "$dir" remote set-url origin "$repo"
    else
        log "Cloning $repo ($ref)"
        rm -rf "$dir"
        git init -q "$dir"
        git -C "$dir" remote add origin "$repo"
    fi

    if ! git -C "$dir" fetch --depth 1 origin "$ref"; then
        log "Shallow fetch of '$ref' failed, falling back to a full fetch"
        git -C "$dir" fetch origin "$ref"
    fi
    git -C "$dir" checkout -q --detach FETCH_HEAD

    git -C "$dir" rev-parse HEAD
}

# verify_sha256 <file> <expected>
# Checks a downloaded file against an expected SHA256. An empty <expected>
# skips the check (e.g. when a URL is overridden without a matching checksum).
verify_sha256() {
    local file="$1" expected="$2"
    if [[ -z "$expected" ]]; then
        log "Warning: no SHA256 provided for $(basename "$file"), skipping verification"
        return 0
    fi
    local actual
    actual="$(sha256sum "$file" | cut -d' ' -f1)"
    if [[ "$actual" != "$expected" ]]; then
        printf 'ERROR: checksum mismatch for %s\n  expected: %s\n  actual:   %s\n' \
            "$(basename "$file")" "$expected" "$actual" >&2
        return 1
    fi
    log "Verified SHA256 of $(basename "$file")"
}

# build_lib <name> <url> <sha256> [configure-args...]
# Downloads, configures (static), builds and installs a library into $PREFIX.
# Results are cached under $BUILD_ROOT/<name>; remove that directory to rebuild.
build_lib() {
    local name="$1" url="$2" sha="$3"
    shift 3

    local src="$BUILD_ROOT/$name"
    local stamp="$src/.installed"
    if [[ -f "$stamp" ]]; then
        # $PREFIX lives in the container, not in the mounted cache, so the
        # files must be reinstalled on every run.
        log "Skipping $name build: already built (reinstalling into $PREFIX)"
        make -C "$src" install
        return 0
    fi

    log "Downloading $name: $url"
    rm -rf "$src"
    mkdir -p "$src"
    curl -fsSL "$url" -o "$BUILD_ROOT/$name.tar.gz"
    verify_sha256 "$BUILD_ROOT/$name.tar.gz" "$sha"
    tar -xf "$BUILD_ROOT/$name.tar.gz" -C "$src" --strip-components=1 --no-same-owner

    cd "$src"
    log "Building $name"
    ./configure --prefix="$PREFIX" --enable-static --disable-shared "$@"
    make -j"$JOBS"
    make install
    touch "$stamp"
}

# require_component <type> <name>
# Fails if a requested codec/filter is missing from the freshly built binary,
# so that a silent configure drop cannot slip through unnoticed.
require_component() {
    local type="$1" name="$2" list
    # Capture first: piping into `grep -q` can fail under `pipefail` when grep
    # closes the pipe early and ffmpeg dies from SIGPIPE.
    list="$(./ffmpeg -hide_banner "-$type" 2>/dev/null || true)"
    if grep -qw -- "$name" <<< "$list"; then
        log "Confirmed $type: $name"
    else
        printf 'ERROR: %s "%s" was requested but is missing from the build\n' \
            "$type" "$name" >&2
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Optional codec libraries
# ---------------------------------------------------------------------------
if [[ "$WITH_X264" == "1" ]]; then
    X264_COMMIT="$(fetch_git "$X264_REPO" "$X264_REF" "$BUILD_ROOT/x264")"
    log "Building x264"
    cd "$BUILD_ROOT/x264"
    if [[ ! -f config.mak ]]; then
        ./configure --prefix="$PREFIX" --enable-static --disable-cli --disable-opencl
    fi
    make -j"$JOBS"
    make install
else
    X264_COMMIT="disabled"
fi

if [[ "$WITH_X265" == "1" ]]; then
    X265_COMMIT="$(fetch_git "$X265_REPO" "$X265_REF" "$BUILD_ROOT/x265")"
    log "Building x265"
    cd "$BUILD_ROOT/x265"
    cmake -S source -B build \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DENABLE_SHARED=OFF \
        -DENABLE_CLI=OFF
    cmake --build build -j"$JOBS"
    cmake --install build

    # Some x265 versions do not install a pkg-config file; FFmpeg needs one.
    if [[ ! -f "$PREFIX/lib/pkgconfig/x265.pc" && ! -f "$PREFIX/lib64/pkgconfig/x265.pc" ]]; then
        log "Generating x265.pc"
        # Point libdir at wherever the static library actually landed.
        X265_LIBDIR="$PREFIX/lib"
        [[ -f "$PREFIX/lib64/libx265.a" ]] && X265_LIBDIR="$PREFIX/lib64"
        PC_DIR="$X265_LIBDIR/pkgconfig"
        mkdir -p "$PC_DIR"
        cat > "$PC_DIR/x265.pc" <<EOF
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=$X265_LIBDIR
includedir=\${prefix}/include

Name: x265
Description: H.265/HEVC video encoder
Version: ${X265_PC_VERSION:-4.0}
Libs: -L\${libdir} -lx265
Libs.private: -lstdc++ -lm -lpthread -ldl
Cflags: -I\${includedir}
EOF
    fi
else
    X265_COMMIT="disabled"
fi

if [[ "$WITH_OPUS" == "1" ]]; then
    build_lib opus "$OPUS_URL" "$OPUS_SHA256"
    OPUS_INFO="$OPUS_URL"
else
    OPUS_INFO="disabled"
fi

if [[ "$WITH_MP3LAME" == "1" ]]; then
    build_lib lame "$LAME_URL" "$LAME_SHA256" --disable-frontend --disable-decoder
    MP3LAME_INFO="$LAME_URL"
else
    MP3LAME_INFO="disabled"
fi

if [[ "$WITH_VORBIS" == "1" ]]; then
    build_lib ogg "$OGG_URL" "$OGG_SHA256"
    build_lib vorbis "$VORBIS_URL" "$VORBIS_SHA256" --with-ogg="$PREFIX"
    VORBIS_INFO="$VORBIS_URL"
else
    VORBIS_INFO="disabled"
fi

# libgsm has no configure script, so it is built by hand. -fPIC is required to
# link the static library into the PIE ffmpeg executable.
if [[ "$WITH_GSM" == "1" ]]; then
    GSM_SRC="$BUILD_ROOT/gsm"
    if [[ -f "$GSM_SRC/.installed" ]]; then
        log "Skipping gsm build: already built (reinstalling into $PREFIX)"
        install -D -m 0644 "$GSM_SRC/inc/gsm.h" "$PREFIX/include/gsm.h"
        install -D -m 0644 "$GSM_SRC/lib/libgsm.a" "$PREFIX/lib/libgsm.a"
    else
        log "Downloading gsm: $GSM_URL"
        rm -rf "$GSM_SRC"
        mkdir -p "$GSM_SRC"
        curl -fsSL "$GSM_URL" -o "$BUILD_ROOT/gsm.tar.gz"
        verify_sha256 "$BUILD_ROOT/gsm.tar.gz" "$GSM_SHA256"
        tar -xf "$BUILD_ROOT/gsm.tar.gz" -C "$GSM_SRC" --strip-components=1 --no-same-owner
        log "Building gsm"
        make -C "$GSM_SRC" -j"$JOBS" lib/libgsm.a \
            CCFLAGS="-c -O2 -fPIC -DNeedFunctionPrototypes=1 -Wall -Wno-comment"
        install -D -m 0644 "$GSM_SRC/inc/gsm.h" "$PREFIX/include/gsm.h"
        install -D -m 0644 "$GSM_SRC/lib/libgsm.a" "$PREFIX/lib/libgsm.a"
        touch "$GSM_SRC/.installed"
    fi
    GSM_INFO="$GSM_URL"
else
    GSM_INFO="disabled"
fi

# ---------------------------------------------------------------------------
# FFmpeg source
# ---------------------------------------------------------------------------
if [[ -n "$FFMPEG_TARBALL_URL" ]]; then
    log "Downloading FFmpeg tarball: $FFMPEG_TARBALL_URL"
    SRC="$BUILD_ROOT/ffmpeg-src"
    rm -rf "$SRC"
    mkdir -p "$SRC"
    curl -fsSL "$FFMPEG_TARBALL_URL" -o "$BUILD_ROOT/ffmpeg.tar"
    tar -xf "$BUILD_ROOT/ffmpeg.tar" -C "$SRC" --strip-components=1 --no-same-owner
    FFMPEG_SOURCE_INFO="$FFMPEG_TARBALL_URL"
    FFMPEG_REF_INFO="n/a (release tarball)"
    FFMPEG_COMMIT="tarball: $FFMPEG_TARBALL_URL"
elif [[ -n "$FFMPEG_SOURCE_DIR" ]]; then
    log "Using mounted FFmpeg source tree: $FFMPEG_SOURCE_DIR"
    SRC="$FFMPEG_SOURCE_DIR"
    FFMPEG_SOURCE_INFO="$FFMPEG_SOURCE_DIR"
    FFMPEG_REF_INFO="n/a (local source tree)"
    FFMPEG_COMMIT="$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo 'local source tree')"
else
    FFMPEG_COMMIT="$(fetch_git "$FFMPEG_REPO" "$FFMPEG_REF" "$BUILD_ROOT/ffmpeg")"
    SRC="$BUILD_ROOT/ffmpeg"
    FFMPEG_SOURCE_INFO="$FFMPEG_REPO"
    FFMPEG_REF_INFO="$FFMPEG_REF"
fi

# ---------------------------------------------------------------------------
# Configure and build FFmpeg
# ---------------------------------------------------------------------------
log "Configuring FFmpeg"
cd "$SRC"

EXTRA_CFLAGS="-I$PREFIX/include"
EXTRA_LDFLAGS="-L$PREFIX/lib -L$PREFIX/lib64"

CONFIGURE_ARGS=(
    --prefix="$PREFIX"
    --disable-doc
    --disable-ffplay
    --enable-gpl
    --enable-version3
    --pkg-config-flags=--static
)

[[ "$WITH_ZLIB" == "1" ]] && CONFIGURE_ARGS+=(--enable-zlib)
# drawtext requires freetype; harfbuzz and fontconfig are optional.
[[ "$WITH_FREETYPE" == "1" ]] && CONFIGURE_ARGS+=(--enable-libfreetype)
[[ "$WITH_HARFBUZZ" == "1" ]] && CONFIGURE_ARGS+=(--enable-libharfbuzz)
[[ "$WITH_FONTCONFIG" == "1" ]] && CONFIGURE_ARGS+=(--enable-libfontconfig)
[[ "$WITH_X264" == "1" ]] && CONFIGURE_ARGS+=(--enable-libx264)
[[ "$WITH_X265" == "1" ]] && CONFIGURE_ARGS+=(--enable-libx265)
[[ "$WITH_OPUS" == "1" ]] && CONFIGURE_ARGS+=(--enable-libopus)
[[ "$WITH_MP3LAME" == "1" ]] && CONFIGURE_ARGS+=(--enable-libmp3lame)
[[ "$WITH_VORBIS" == "1" ]] && CONFIGURE_ARGS+=(--enable-libvorbis)
[[ "$WITH_GSM" == "1" ]] && CONFIGURE_ARGS+=(--enable-libgsm)
[[ "$WITH_VULKAN" == "1" ]] && CONFIGURE_ARGS+=(--enable-vulkan)

if [[ "$WITH_CUDA" == "1" ]]; then
    EXTRA_CFLAGS+=" -I$CUDA_HOME/include"
    EXTRA_LDFLAGS+=" -L$CUDA_HOME/lib64"
    # NVENC/NVDEC/CUVID: the driver API is loaded at runtime.
    CONFIGURE_ARGS+=(
        --enable-cuda
        --enable-ffnvcodec
    )
    [[ "$WITH_NVENC" == "1" ]] && CONFIGURE_ARGS+=(--enable-nvenc)
    [[ "$WITH_NVDEC" == "1" ]] && CONFIGURE_ARGS+=(--enable-nvdec)
    [[ "$WITH_CUVID" == "1" ]] && CONFIGURE_ARGS+=(--enable-cuvid)
    if [[ "$WITH_CUDA_FILTERS" == "1" ]]; then
        # nvcc compiles the CUDA filters' kernels. cuda_nvcc is on FFmpeg's
        # nonfree list, so this makes the binaries nonfree/unredistributable.
        CONFIGURE_ARGS+=(
            --enable-cuda-nvcc
            --enable-nonfree
            --nvcc="$CUDA_HOME/bin/nvcc"
        )
    fi
fi

CONFIGURE_ARGS+=(--extra-cflags="$EXTRA_CFLAGS" --extra-ldflags="$EXTRA_LDFLAGS")

if [[ "$WITH_VULKAN" == "1" ]]; then VULKAN_INFO="enabled"; else VULKAN_INFO="disabled"; fi
if [[ "$WITH_CUDA" != "1" ]]; then
    CUDA_INFO="disabled"
elif [[ "$WITH_CUDA_FILTERS" == "1" ]]; then
    CUDA_INFO="enabled, including nonfree CUDA filters ($CUDA_HOME)"
else
    CUDA_INFO="enabled, NVENC/NVDEC/CUVID only ($CUDA_HOME)"
fi

if [[ -n "$FFMPEG_CONFIGURE_EXTRA" ]]; then
    # Evaluated as shell so quoted values survive, e.g.
    #   FFMPEG_CONFIGURE_EXTRA='--extra-cflags="-DFOO=bar baz"'
    # Only pass trusted values: they run inside the build container.
    eval "EXTRA_ARGS=($FFMPEG_CONFIGURE_EXTRA)"
    CONFIGURE_ARGS+=("${EXTRA_ARGS[@]}")
fi

./configure "${CONFIGURE_ARGS[@]}"

log "Building FFmpeg (jobs: $JOBS)"
make -j"$JOBS"

# Verify that everything requested actually made it into the binary.
[[ "$WITH_X264" == "1" ]]     && require_component encoders libx264
[[ "$WITH_X265" == "1" ]]     && require_component encoders libx265
[[ "$WITH_OPUS" == "1" ]]     && require_component encoders libopus
[[ "$WITH_MP3LAME" == "1" ]]  && require_component encoders libmp3lame
[[ "$WITH_VORBIS" == "1" ]]   && require_component encoders libvorbis
[[ "$WITH_GSM" == "1" ]]      && require_component encoders libgsm
[[ "$WITH_FREETYPE" == "1" ]] && require_component filters drawtext
[[ "$WITH_VULKAN" == "1" ]]   && require_component filters avgblur_vulkan
[[ "$WITH_CUDA" == "1" ]]     && require_component hwaccels cuda
[[ "$WITH_CUDA" == "1" && "$WITH_NVENC" == "1" ]] && require_component encoders h264_nvenc
[[ "$WITH_CUDA" == "1" && "$WITH_NVENC" == "1" ]] && require_component encoders hevc_nvenc
[[ "$WITH_CUDA" == "1" && "$WITH_CUVID" == "1" ]] && require_component decoders h264_cuvid
[[ "$WITH_CUDA" == "1" && "$WITH_CUDA_FILTERS" == "1" ]] && require_component filters scale_cuda

# Native codecs that are always expected.
require_component encoders aac
require_component decoders mp3float

# ---------------------------------------------------------------------------
# Publish results
# ---------------------------------------------------------------------------
log "Publishing binaries to $OUTPUT_DIR"
install -m 0755 ffmpeg ffprobe "$OUTPUT_DIR/"

{
    echo "FFmpeg build information"
    echo "========================"
    echo "Built:        $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Base image:   Red Hat UBI 10"
    echo "FFmpeg source: $FFMPEG_SOURCE_INFO"
    echo "FFmpeg ref:    $FFMPEG_REF_INFO"
    echo "FFmpeg commit: $FFMPEG_COMMIT"
    echo "x264 commit:  $X264_COMMIT"
    echo "x265 commit:  $X265_COMMIT"
    echo "opus source:  $OPUS_INFO"
    echo "mp3lame src:  $MP3LAME_INFO"
    echo "vorbis src:   $VORBIS_INFO"
    echo "gsm source:   $GSM_INFO"
    echo "vulkan:       $VULKAN_INFO"
    echo "cuda:         $CUDA_INFO"
    echo
    echo "--- ffmpeg -version ---"
    ./ffmpeg -version
    echo
    echo "--- linked libraries ---"
    ldd ./ffmpeg || true
} > "$OUTPUT_DIR/BUILD_INFO.txt"

( cd "$OUTPUT_DIR" && sha256sum ffmpeg ffprobe > SHA256SUMS )

log "Done. Output:"
ls -lh "$OUTPUT_DIR"
