# FFmpeg builder container

A Podman builder image based on **Red Hat UBI 10** that pulls FFmpeg source
from git (or a release tarball), compiles it, and publishes `ffmpeg` and
`ffprobe` into a directory on the host.

The image contains the toolchain only. Sources are fetched and compiled when
the container runs, so you can build any branch, tag or commit without
rebuilding the image.

## Quick start

```bash
make image     # build the container image
make build     # compile FFmpeg and write binaries to ./output
```

Result:

```
output/
├── BUILD_INFO.txt   # versions, commits, configure output
├── SHA256SUMS
├── ffmpeg
└── ffprobe
```

Run it:

```bash
./output/ffmpeg -version
```

## How it works

- `Containerfile` – UBI 10 + GCC, git, CMake, zlib/freetype/fontconfig headers.
  NASM is not in the UBI 10 repos, so it is built from source for FFmpeg's
  x86 assembly optimizations.
- `build-ffmpeg.sh` – runs inside the container: clones/updates the source
  repos, builds optional codec libraries, configures and compiles FFmpeg, then
  copies the binaries to `/output`.
- `Makefile` – wraps `podman build` / `podman run` and bind-mounts
  `./output` into the container.

By default x264 and x265 are built from source and linked in, so H.264 and
H.265 encoding work. Opus, MP3 (libmp3lame) and Vorbis support are also built
from source and linked in. FFmpeg is configured with `--enable-gpl
--enable-version3` (required by x264).

## Choosing the source repository

The official FFmpeg git repo is used by default
(`https://git.ffmpeg.org/ffmpeg.git`, branch `master`). Any mirror or fork
works too:

```bash
make build RUN_ARGS='-e FFMPEG_REPO=https://github.com/FFmpeg/FFmpeg.git -e FFMPEG_REF=n8.0'
```

Build a release tarball instead of git:

```bash
make build RUN_ARGS='-e FFMPEG_TARBALL_URL=https://ffmpeg.org/releases/ffmpeg-8.0.tar.xz'
```

Build from a checkout already on the host:

```bash
make build RUN_ARGS='-v /path/to/ffmpeg:/src:Z -e FFMPEG_SOURCE_DIR=/src'
```

## Configuration

All settings are environment variables passed with `podman run -e` (or
`make build RUN_ARGS='-e VAR=value ...'`).

| Variable | Default | Description |
| --- | --- | --- |
| `FFMPEG_REPO` | `https://git.ffmpeg.org/ffmpeg.git` | FFmpeg git repository |
| `FFMPEG_REF` | `master` | Branch, tag or commit |
| `FFMPEG_TARBALL_URL` | – | Use a release tarball instead of git |
| `FFMPEG_SOURCE_DIR` | – | Use a mounted source tree instead |
| `X264_REPO` | `https://code.videolan.org/videolan/x264.git` | x264 repository |
| `X264_REF` | `stable` | x264 branch/tag/commit |
| `X265_REPO` | `https://bitbucket.org/multicoreware/x265_git.git` | x265 repository |
| `X265_REF` | `master` | x265 branch/tag/commit |
| `WITH_X264` | `1` | Build and link x264 |
| `WITH_X265` | `1` | Build and link x265 |
| `WITH_ZLIB` | `1` | Enable zlib |
| `WITH_FREETYPE` | `1` | Enable freetype/harfbuzz/fontconfig (drawtext) |
| `WITH_OPUS` | `1` | Build and link libopus (Opus encoding) |
| `WITH_MP3LAME` | `1` | Build and link libmp3lame (MP3 encoding) |
| `WITH_VORBIS` | `1` | Build and link libvorbis/libogg (Vorbis encoding) |
| `OPUS_URL` | Xiph 1.4 tarball | Opus source tarball URL |
| `LAME_URL` | SourceForge 3.100 tarball | libmp3lame source tarball URL |
| `VORBIS_URL` | Xiph 1.3.7 tarball | libvorbis source tarball URL |
| `OGG_URL` | Xiph 1.3.5 tarball | libogg source tarball URL |
| `OPUS_SHA256` / `LAME_SHA256` / `VORBIS_SHA256` / `OGG_SHA256` | pinned | Expected checksums; set empty to skip when overriding a URL |
| `JOBS` | `nproc` | Parallel build jobs |
| `FFMPEG_CONFIGURE_EXTRA` | – | Extra `./configure` flags, e.g. `--enable-libvpx`. Evaluated as shell, so quoted values work; only pass trusted input. |
| `OUTPUT_DIR` | `/output` | Where binaries are published |

Downloaded sources are checksum-verified. After building, the script checks
that every requested codec is actually present in the binary and fails the
build otherwise (a missing `drawtext` filter is only warned about).

Examples:

```bash
# Minimal build, no external codecs
make build RUN_ARGS='-e WITH_X264=0 -e WITH_X265=0 -e WITH_OPUS=0 -e WITH_MP3LAME=0 -e WITH_VORBIS=0'

# Latest release branch, more jobs
make build RUN_ARGS='-e FFMPEG_REF=release/8.0 -e JOBS=8'

# Keep sources/objects between runs for faster rebuilds
make build CACHE=1
```

## Notes

- The binaries are dynamically linked against UBI 10 system libraries
  (glibc, zlib, freetype, fontconfig); x264/x265 are linked statically. They
  run on RHEL/UBI 10 and newer distributions (e.g. current Fedora). For an
  older target, build and run inside a matching container.
- `:Z` on the bind mount relabels the output directory for SELinux; drop it on
  systems without SELinux.
- The build takes a while (FFmpeg plus x264/x265). With `CACHE=1` the source
  trees and object files in `.build-cache/` are reused, making rebuilds much
  faster.
- Files written to `output/` are owned by your user when Podman runs rootless.
