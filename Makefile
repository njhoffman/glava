# Compatibility wrapper for packaging scripts that run `make && make install`; use meson directly
# instead (see README.md). It builds in its own directory, so meson build directories are never touched.
#   make [BUILD=debug] [INSTALL=standalone] [PREFIX=/usr]    configure (again when the options change) and build
#   make [DESTDIR=...] install                 meson install
#   make clean                                 remove the build directory
.PHONY: all install clean

BUILD_DIR  = build-make
PREFIX    ?= /usr
MESON_OPTS = -Dobs=disabled -Dconfig-tool=false --prefix=$(PREFIX)

ifeq ($(BUILD),debug)
    MESON_OPTS += --buildtype=debug
else ifdef BUILD
    $(warning ignoring BUILD=$(BUILD): only BUILD=debug is supported)
endif

ifeq ($(INSTALL),standalone)
    MESON_OPTS += -Dstandalone=true
else ifdef INSTALL
    $(warning ignoring INSTALL=$(INSTALL): only INSTALL=standalone is supported)
endif

# meson reads CC and CFLAGS only when it sets up a build directory, so a change to any of these
# sets it up again (in BUILD_DIR, never anywhere else)
STATE = $(BUILD)|$(INSTALL)|$(PREFIX)|$(CC)|$(CFLAGS)|$(DESTDIR)
export CFLAGS DESTDIR

all:
	@state='$(STATE)'; \
	if [ ! -f '$(BUILD_DIR)/build.ninja' ]; then \
	    meson setup '$(BUILD_DIR)' $(MESON_OPTS) || exit 1; \
	elif [ "$$state" != "$$(cat '$(BUILD_DIR)/make_state' 2>/dev/null)" ]; then \
	    meson setup --wipe '$(BUILD_DIR)' $(MESON_OPTS) || exit 1; \
	fi; \
	printf '%s\n' "$$state" > '$(BUILD_DIR)/make_state'
	ninja -C '$(BUILD_DIR)'

install:
	meson install -C '$(BUILD_DIR)'

clean:
	rm -rf '$(BUILD_DIR)'
