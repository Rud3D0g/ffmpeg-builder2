include config.mk

IMAGE       ?= localhost/ffmpeg-builder:10
OUTPUT_DIR  ?= $(CURDIR)/output
BUILD_CACHE ?= $(CURDIR)/.build-cache
PODMAN      ?= podman
RUN_ARGS    ?=
CACHE       ?=

# CACHE=1 keeps the source trees and object files between runs.
BUILD_MOUNT = $(if $(filter 1 yes true,$(CACHE)),-v $(BUILD_CACHE):/build:Z,)

# Image-level settings become podman build arguments.
IMAGE_BUILD_ARGS = \
  --build-arg NASM_VERSION=$(NASM_VERSION) \
  --build-arg CUDA_VERSION=$(CUDA_VERSION) \
  --build-arg NV_CODEC_HEADERS_REF=$(NV_CODEC_HEADERS_REF) \
  --build-arg VULKAN_VERSION=$(VULKAN_VERSION)

# Everything else is passed to the container as an environment variable.
RUNTIME_VARS = \
  FFMPEG_REPO FFMPEG_REF FFMPEG_TARBALL_URL FFMPEG_SOURCE_DIR \
  X264_REPO X264_REF X265_REPO X265_REF \
  OPUS_URL OPUS_SHA256 LAME_URL LAME_SHA256 \
  VORBIS_URL VORBIS_SHA256 OGG_URL OGG_SHA256 GSM_URL GSM_SHA256 \
  WITH_X264 WITH_X265 WITH_ZLIB WITH_FREETYPE WITH_HARFBUZZ WITH_FONTCONFIG \
  WITH_OPUS WITH_MP3LAME WITH_VORBIS WITH_GSM \
  WITH_VULKAN WITH_CUDA WITH_NVENC WITH_NVDEC WITH_CUVID WITH_CUDA_FILTERS \
  JOBS FFMPEG_CONFIGURE_EXTRA CUDA_HOME

RUN_ENV = $(foreach v,$(RUNTIME_VARS),-e '$(v)=$($(v))')

.PHONY: all image build shell clean distclean

all: build

image:
	$(PODMAN) build -t $(IMAGE) -f Containerfile $(IMAGE_BUILD_ARGS) .

build: image
	mkdir -p $(OUTPUT_DIR) $(if $(BUILD_MOUNT),$(BUILD_CACHE))
	$(PODMAN) run --rm \
	  -v $(OUTPUT_DIR):/output:Z \
	  $(BUILD_MOUNT) \
	  $(RUN_ENV) \
	  $(RUN_ARGS) \
	  $(IMAGE)

# Interactive shell inside the builder image (useful for debugging).
shell: image
	mkdir -p $(OUTPUT_DIR)
	$(PODMAN) run --rm -it \
	  -v $(OUTPUT_DIR):/output:Z \
	  $(BUILD_MOUNT) \
	  $(RUN_ENV) \
	  --entrypoint /bin/bash \
	  $(IMAGE)

clean:
	rm -rf $(OUTPUT_DIR)

distclean: clean
	rm -rf $(BUILD_CACHE)
