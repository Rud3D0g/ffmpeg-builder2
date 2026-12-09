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
LAME_URL="${LAME_URL:-https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz}"
VORBIS_URL="${VORBIS_URL:-https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.gz}"
OGG_URL="${OGG_URL:-https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.gz}"

WITH_X264="${WITH_X264:-1}"
WITH_X265="${WITH_X265:-1}"
WITH_ZLIB="${WITH_ZLIB:-1}"
WITH_FREETYPE="${WITH_FREETYPE:-1}"
WITH_OPUS="${WITH_OPUS:-1}"
WITH_MP3LAME="${WITH_MP3LAME:-1}"
WITH_VORBIS="${WITH_VORBIS:-1}"

BUILD_ROOT="${BUILD_ROOT:-/build}"
OUTPUT_DIR="${OUTPUT_DIR:-/output}"
PREFIX="${PREFIX:-/usr/local}"
JOBS="${JOBS:-$(nproc)}"
FFMPEG_CONFIGURE_EXTRA="${FFMPEG_CONFIGURE_EXTRA:-}"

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

# build_tarball <name> <url> <configure-command...>
# Downloads and builds an autotools-based library from a release tarball,
# skipping the work if it is already installed under $PREFIX.
build_tarball() {
    local name="$1" url="$2"
    shift 2

    if pkg-config --exists "$name"; then
        log "Skipping $name: already installed"
        return 0
    fi

    local src="$BUILD_ROOT/$name"
    local stamp="$src/.built-$name"
    if [[ -f "$stamp" ]]; then
        log "Skipping $name: already built (remove $stamp to rebuild)"
        return 0
    fi

    log "Downloading $name: $url"
    rm -rf "$src"
    mkdir -p "$src"
    curl -fsSL "$url" -o "$BUILD_ROOT/$name.tar.gz"
    tar -xf "$BUILD_ROOT/$name.tar.gz" -C "$src" --strip-components=1 --no-same-owner

    cd "$src"
    log "Building $name"
    "$@"
    touch "$stamp"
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
        PC_DIR="$PREFIX/lib/pkgconfig"
        [[ -d "$PREFIX/lib64" ]] && PC_DIR="$PREFIX/lib64/pkgconfig"
        mkdir -p "$PC_DIR"
        cat > "$PC_DIR/x265.pc" <<EOF
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib64
includedir=\${prefix}/include

Name: x265
Description: H.265/HEVC video encoder
Version: 4.0
Libs: -L\${libdir} -lx265
Libs.private: -lstdc++ -lm -lpthread -ldl
Cflags: -I\${includedir}
EOF
    fi
else
    X265_COMMIT="disabled"
fi

if [[ "$WITH_OPUS" == "1" ]]; then
    build_tarball opus "$OPUS_URL" \
        bash -c './configure --prefix="$0" --enable-static --disable-shared && make -j"$1" && make install' "$PREFIX" "$JOBS"
    OPUS_INFO="$OPUS_URL"
else
    OPUS_INFO="disabled"
fi

if [[ "$WITH_MP3LAME" == "1" ]]; then
    build_tarball lame "$LAME_URL" \
        bash -c './configure --prefix="$0" --enable-static --disable-shared --disable-frontend --disable-decoder && make -j"$1" && make install' "$PREFIX" "$JOBS"
    MP3LAME_INFO="$LAME_URL"
else
    MP3LAME_INFO="disabled"
fi

if [[ "$WITH_VORBIS" == "1" ]]; then
    build_tarball ogg "$OGG_URL" \
        bash -c './configure --prefix="$0" --enable-static --disable-shared && make -j"$1" && make install' "$PREFIX" "$JOBS"
    build_tarball vorbis "$VORBIS_URL" \
        bash -c './configure --prefix="$0" --enable-static --disable-shared --with-ogg="$0" && make -j"$1" && make install' "$PREFIX" "$JOBS"
    VORBIS_INFO="$VORBIS_URL"
else
    VORBIS_INFO="disabled"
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

CONFIGURE_ARGS=(
    --prefix="$PREFIX"
    --disable-doc
    --disable-ffplay
    --enable-gpl
    --enable-version3
    --pkg-config-flags=--static
    --extra-cflags="-I$PREFIX/include"
    --extra-ldflags="-L$PREFIX/lib -L$PREFIX/lib64"
)

[[ "$WITH_ZLIB" == "1" ]] && CONFIGURE_ARGS+=(--enable-zlib)
[[ "$WITH_FREETYPE" == "1" ]] && CONFIGURE_ARGS+=(--enable-libfreetype --enable-libfontconfig)
[[ "$WITH_X264" == "1" ]] && CONFIGURE_ARGS+=(--enable-libx264)
[[ "$WITH_X265" == "1" ]] && CONFIGURE_ARGS+=(--enable-libx265)
[[ "$WITH_OPUS" == "1" ]] && CONFIGURE_ARGS+=(--enable-libopus)
[[ "$WITH_MP3LAME" == "1" ]] && CONFIGURE_ARGS+=(--enable-libmp3lame)
[[ "$WITH_VORBIS" == "1" ]] && CONFIGURE_ARGS+=(--enable-libvorbis)

if [[ -n "$FFMPEG_CONFIGURE_EXTRA" ]]; then
    read -r -a EXTRA_ARGS <<< "$FFMPEG_CONFIGURE_EXTRA"
    CONFIGURE_ARGS+=("${EXTRA_ARGS[@]}")
fi

./configure "${CONFIGURE_ARGS[@]}"

log "Building FFmpeg (jobs: $JOBS)"
make -j"$JOBS"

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
