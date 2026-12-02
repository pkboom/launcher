APP := build/Launcher.app
INSTALL_DIR := $(HOME)/Applications

.PHONY: build test app install run clean

build:
	swift build

test:
	swift test

app:
	./scripts/bundle.sh

install: app
	mkdir -p "$(INSTALL_DIR)"
	-pkill -x Launcher
	rm -rf "$(INSTALL_DIR)/Launcher.app"
	cp -R "$(APP)" "$(INSTALL_DIR)/"
	open "$(INSTALL_DIR)/Launcher.app"

run: app
	-pkill -x Launcher
	open $(APP) --args --show

clean:
	rm -rf .build build
