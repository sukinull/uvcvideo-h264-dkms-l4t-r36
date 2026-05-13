# Makefile — thin wrapper that hands off to install.sh / uninstall.sh.
# The real lifecycle logic lives in those scripts so users can run them
# directly without 'make' if they prefer.

PACKAGE_NAME    := uvcvideo-h264-l4t-r36
PACKAGE_VERSION := 0.1.0

.PHONY: help install uninstall reinstall status build-local clean test \
        disable-conflicting-udev

help:
	@echo "Targets:"
	@echo "  make install                    sudo ./install.sh"
	@echo "  make uninstall                  sudo ./uninstall.sh"
	@echo "  make reinstall                  uninstall + install"
	@echo "  make disable-conflicting-udev   quarantine libuvc-theta unbind rules"
	@echo "  make status                     dkms status for this package"
	@echo "  make build-local                build into ./build/ without installing"
	@echo "  make test                       run tests/test-theta-v.sh"
	@echo "  make clean                      wipe ./build/"

install:
	sudo ./install.sh

uninstall:
	sudo ./uninstall.sh

reinstall: uninstall install

disable-conflicting-udev:
	sudo ./scripts/disable-conflicting-udev.sh

status:
	@dkms status 2>/dev/null | grep -E "^$(PACKAGE_NAME)" || echo "(not installed)"

build-local:
	@for cmd in patch make python3; do \
	    command -v $$cmd >/dev/null || { echo "missing: $$cmd" >&2; exit 1; }; \
	done
	@test -d /lib/modules/$$(uname -r)/build || { \
	    echo "missing kernel build dir; install nvidia-l4t-kernel-headers" >&2; \
	    exit 1; \
	}
	./src/prepare.sh
	$(MAKE) -C /lib/modules/$$(uname -r)/build M=$$(pwd)/build/drivers/media/usb/uvc modules
	@echo
	@ls -la build/drivers/media/usb/uvc/uvcvideo.ko

clean:
	rm -rf build
	$(MAKE) -C /lib/modules/$$(uname -r)/build M=$$(pwd)/build/drivers/media/usb/uvc clean 2>/dev/null || true

test:
	./tests/test-theta-v.sh
