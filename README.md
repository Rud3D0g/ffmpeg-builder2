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
  x86 assembly optimizations. The NVIDIA CUDA toolkit (nvcc + driver headers)
  comes from NVIDIA's RHEL 10 repo, and ffnvcodec headers, Vulkan
  headers/loader and the glslang GLSL compiler are built from pinned sources.
- `build-ffmpeg.sh` – runs inside the container: clones/updates the source
  repos, builds optional codec libraries, configures and compiles FFmpeg, then
  copies the binaries to `/output`.
- `config.mk` – every build setting in one place; the `Makefile` forwards them
  to `podman build` / `podman run`.
- `Makefile` – wraps `podman build` / `podman run` and bind-mounts
  `./output` into the container.

By default x264 and x265 are built from source and linked in, so H.264 and
H.265 encoding work. Opus, MP3 (libmp3lame), Vorbis and GSM (libgsm) support
are also built from source and linked in. FFmpeg is configured with
`--enable-gpl --enable-version3` (required by x264). AAC encoding and MP3
decoding use FFmpeg's own codecs and are always available.

Vulkan filters and NVIDIA CUDA/NVENC/NVDEC/CUVID support are enabled by
default as well; disable them with `WITH_VULKAN=0` / `WITH_CUDA=0` if you do
not need them.

Note that FFmpeg lists the CUDA filter compiler (`cuda_nvcc`) as nonfree, so
`WITH_CUDA_FILTERS=1` (the default) passes `--enable-nonfree` and makes the
resulting binaries non-redistributable. Set `WITH_CUDA_FILTERS=0` to keep
NVENC/NVDEC/CUVID without the CUDA filters and stay redistributable.

## Choosing the source repository

The official FFmpeg git repo is used by default
(`https://git.ffmpeg.org/ffmpeg.git`, branch `master`). Any mirror or fork
works too:

```bash
make build FFMPEG_REPO=https://github.com/FFmpeg/FFmpeg.git FFMPEG_REF=n8.0
```

Build a release tarball instead of git:

```bash
make build FFMPEG_TARBALL_URL=https://ffmpeg.org/releases/ffmpeg-8.0.tar.xz
```

Build from a checkout already on the host:

```bash
make build FFMPEG_SOURCE_DIR=/src RUN_ARGS='-v /path/to/ffmpeg:/src:Z'
```

## Configuration

All build settings (tool versions, sources, modules) live in
[`config.mk`](config.mk). Image-level settings are passed
to `podman build --build-arg`, everything else to the build container as an
environment variable. Any value can be overridden on the command line:

```bash
make build WITH_X264=0 CUDA_VERSION=13.4
```

Changing an image-level setting requires rebuilding the image (`make image`, or
`make build`, which does it automatically). `RUN_ARGS` still passes arbitrary
extra flags to `podman run`.

| Variable | Default | Description |
| --- | --- | --- |
| `NASM_VERSION` | `2.16.03` | NASM version built into the image |
| `CUDA_VERSION` | `13.5` | CUDA toolkit version in the image (dotted form) |
| `NV_CODEC_HEADERS_REF` | `n13.1.15.0` | ffnvcodec headers tag |
| `VULKAN_VERSION` | `vulkan-sdk-1.4.370.0` | Tag shared by Vulkan-Headers, Vulkan-Loader, SPIRV-Headers and glslang |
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
| `WITH_FREETYPE` | `1` | Enable freetype (drawtext) |
| `WITH_HARFBUZZ` | `1` | Enable harfbuzz text shaping |
| `WITH_FONTCONFIG` | `1` | Enable fontconfig font discovery |
| `WITH_OPUS` | `1` | Build and link libopus (Opus encoding) |
| `WITH_MP3LAME` | `1` | Build and link libmp3lame (MP3 encoding) |
| `WITH_VORBIS` | `1` | Build and link libvorbis/libogg (Vorbis encoding) |
| `WITH_GSM` | `1` | Build and link libgsm (GSM encoding) |
| `WITH_VULKAN` | `1` | Enable Vulkan |
| `WITH_CUDA` | `1` | Master switch for the CUDA family below |
| `WITH_NVENC` | `1` | NVIDIA hardware encoders |
| `WITH_NVDEC` | `1` | NVIDIA hardware decoders |
| `WITH_CUVID` | `1` | NVIDIA CUVID decoders |
| `WITH_CUDA_FILTERS` | `1` | Also build the nvcc-based CUDA filters (sets `--enable-nonfree`) |
| `OPUS_URL` | Xiph 1.4 tarball | Opus source tarball URL |
| `LAME_URL` | SourceForge 3.100 tarball | libmp3lame source tarball URL |
| `VORBIS_URL` | Xiph 1.3.7 tarball | libvorbis source tarball URL |
| `OGG_URL` | Xiph 1.3.5 tarball | libogg source tarball URL |
| `GSM_URL` | quut.com 1.0.22 tarball | libgsm source tarball URL |
| `OPUS_SHA256` / `LAME_SHA256` / `VORBIS_SHA256` / `OGG_SHA256` / `GSM_SHA256` | pinned | Expected checksums; set empty to skip when overriding a URL |
| `CUDA_HOME` | `/usr/local/cuda` | CUDA toolkit location inside the image |
| `JOBS` | `nproc` | Parallel build jobs |
| `FFMPEG_CONFIGURE_EXTRA` | – | Extra `./configure` flags, e.g. `--enable-libvpx`. Evaluated as shell, so quoted values work; only pass trusted input. |
| `OUTPUT_DIR` | `./output` | Host directory for the binaries (mounted at `/output`) |

Downloaded codec libraries are checksum-verified (the FFmpeg tarball is not).
After building, the script checks that every requested codec, filter and
hwaccel is actually present in the binary and fails the build otherwise.

Examples:

```bash
# Minimal build, no external codecs or GPU support
make build WITH_X264=0 WITH_X265=0 WITH_OPUS=0 WITH_MP3LAME=0 WITH_VORBIS=0 WITH_GSM=0 WITH_VULKAN=0 WITH_CUDA=0

# Latest release branch, more jobs
make build FFMPEG_REF=release/8.0 JOBS=8

# NVENC/NVDEC/CUVID without the nonfree CUDA filters
make build WITH_CUDA_FILTERS=0

# Keep sources/objects between runs for faster rebuilds
make build CACHE=1
```

## Notes

- The binaries are dynamically linked against UBI 10 system libraries
  (glibc, zlib, freetype, fontconfig, harfbuzz); x264/x265 are linked
  statically. They run on RHEL/UBI 10 and newer distributions
  (e.g. current Fedora). For an older target, build and run inside a
  matching container.
- CUDA is only needed at build time (nvcc). Running NVENC/NVDEC/CUVID or the
  CUDA filters needs an NVIDIA driver on the host plus the NVIDIA container
  toolkit, e.g. `make build RUN_ARGS='--device nvidia.com/gpu=all'`. The CUDA
  driver library is loaded at runtime; no CUDA runtime library is linked in.
  With `WITH_CUDA_FILTERS=1` the output is nonfree/unredistributable.
- `CUDA_VERSION` selects the toolkit from NVIDIA's RHEL 10 repo. That repo
  currently only carries CUDA 13.x (13.0–13.5), so older versions such as
  12.8 or 12.6 cannot be installed for UBI 10 even though the setting accepts
  them; `podman build` will fail with a "no match" error. For older CUDA, use
  a matching base image instead.
- Vulkan is loaded at runtime (`libvulkan.so.1` via `dlopen`), not linked, so
  the machine using the binary needs the Vulkan loader and an ICD
  (e.g. `mesa-vulkan-drivers`).
- `:Z` on the bind mount relabels the output directory for SELinux; drop it on
  systems without SELinux.
- The build takes a while (FFmpeg plus x264/x265). With `CACHE=1` the source
  trees and object files in `.build-cache/` are reused, making rebuilds much
  faster.
- Files written to `output/` are owned by your user when Podman runs rootless.
