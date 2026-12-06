IMAGE       ?= localhost/ffmpeg-builder:10
OUTPUT_DIR  ?= $(CURDIR)/output
BUILD_CACHE ?= $(CURDIR)/.build-cache
PODMAN      ?= podman
RUN_ARGS    ?=
CACHE       ?=

# CACHE=1 keeps the source trees and object files between runs.
BUILD_MOUNT = $(if $(filter 1 yes true,$(CACHE)),-v $(BUILD_CACHE):/build:Z,)

.PHONY: all image build shell clean distclean

all: build

image:
	$(PODMAN) build -t $(IMAGE) -f Containerfile .

build: image
	mkdir -p $(OUTPUT_DIR) $(if $(BUILD_MOUNT),$(BUILD_CACHE))
	$(PODMAN) run --rm \
	  -v $(OUTPUT_DIR):/output:Z \
	  $(BUILD_MOUNT) \
	  $(RUN_ARGS) \
	  $(IMAGE)

# Interactive shell inside the builder image (useful for debugging).
shell: image
	mkdir -p $(OUTPUT_DIR)
	$(PODMAN) run --rm -it \
	  -v $(OUTPUT_DIR):/output:Z \
	  $(BUILD_MOUNT) \
	  --entrypoint /bin/bash \
	  $(IMAGE)

clean:
	rm -rf $(OUTPUT_DIR)

distclean: clean
	rm -rf $(BUILD_CACHE)
