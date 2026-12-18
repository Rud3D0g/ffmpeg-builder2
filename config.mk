# Central build configuration.
#
# Included by the Makefile. Image-level settings are forwarded to
# `podman build --build-arg`; everything else is forwarded to the build
# container as an environment variable (see build-ffmpeg.sh).
#
# Override anything on the command line, e.g.
#   make build WITH_X264=0 CUDA_VERSION=13.4
#
# Values are passed through make, so avoid '$' and '#' in them.

# --- image build arguments (podman build --build-arg) -----------------------
NASM_VERSION         ?= 2.16.03
CUDA_VERSION         ?= 13.5
NV_CODEC_HEADERS_REF ?= n13.1.15.0
VULKAN_VERSION       ?= vulkan-sdk-1.4.370.0

# --- FFmpeg source -----------------------------------------------------------
FFMPEG_REPO        ?= https://git.ffmpeg.org/ffmpeg.git
FFMPEG_REF         ?= master
FFMPEG_TARBALL_URL ?=
FFMPEG_SOURCE_DIR  ?=

# --- codec sources -----------------------------------------------------------
X264_REPO ?= https://code.videolan.org/videolan/x264.git
X264_REF  ?= stable
X265_REPO ?= https://bitbucket.org/multicoreware/x265_git.git
X265_REF  ?= master

OPUS_URL    ?= https://downloads.xiph.org/releases/opus/opus-1.4.tar.gz
OPUS_SHA256 ?= c9b32b4253be5ae63d1ff16eea06b94b5f0f2951b7a02aceef58e3a3ce49c51f
LAME_URL    ?= https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz
LAME_SHA256 ?= ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
VORBIS_URL  ?= https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.gz
VORBIS_SHA256 ?= 0e982409a9c3fc82ee06e08205b1355e5c6aa4c36bca58146ef399621b0ce5ab
OGG_URL     ?= https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.gz
OGG_SHA256  ?= 0eb4b4b9420a0f51db142ba3f9c64b333f826532dc0f48c6410ae51f4799b664
GSM_URL     ?= https://www.quut.com/gsm/gsm-1.0.22.tar.gz
GSM_SHA256  ?= f0072e91f6bb85a878b2f6dbf4a0b7c850c4deb8049d554c65340b3bf69df0ac

# --- modules (1 = build, 0 = skip) -------------------------------------------
WITH_X264        ?= 1
WITH_X265        ?= 1
WITH_ZLIB        ?= 1
WITH_FREETYPE    ?= 1
WITH_HARFBUZZ    ?= 1
WITH_FONTCONFIG  ?= 1
WITH_OPUS        ?= 1
WITH_MP3LAME     ?= 1
WITH_VORBIS      ?= 1
WITH_GSM         ?= 1

# Vulkan and the CUDA family. WITH_CUDA is the master switch; the NV* toggles
# only apply when it is 1.
WITH_VULKAN      ?= 1
WITH_CUDA        ?= 1
WITH_NVENC       ?= 1
WITH_NVDEC       ?= 1
WITH_CUVID       ?= 1
# cuda_nvcc is on FFmpeg's nonfree list: enabling this passes --enable-nonfree.
WITH_CUDA_FILTERS ?= 1

# --- misc --------------------------------------------------------------------
# Host directory where the binaries are written (mounted at /output).
OUTPUT_DIR             ?= $(CURDIR)/output
# Empty JOBS/CUDA_HOME fall back to nproc and /usr/local/cuda in the container.
JOBS                   ?=
CUDA_HOME              ?=
FFMPEG_CONFIGURE_EXTRA ?=
