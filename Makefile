APP_NAME := Muffle
APP_BUNDLE := build/$(APP_NAME).app
DRIVER_BUNDLE := build/$(APP_NAME).driver
INSTALLER_PKG := build/$(APP_NAME)-Installer.pkg
RUST_LIB := rust-denoiser/target/release/libmuffle_df.a
SWIFT_BIN := MuffleApp/.build/release/MuffleApp

.PHONY: all rust swift app driver pkg install-driver uninstall-driver run clean

all: app driver

rust:
	MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --manifest-path rust-denoiser/Cargo.toml

swift: rust
	cd MuffleApp && swift build --disable-sandbox -c release

app: swift driver
	rm -rf $(APP_BUNDLE)
	mkdir -p $(APP_BUNDLE)/Contents/MacOS $(APP_BUNDLE)/Contents/Resources
	cp $(SWIFT_BIN) $(APP_BUNDLE)/Contents/MacOS/MuffleApp
	cp MuffleApp/Info.plist $(APP_BUNDLE)/Contents/Info.plist
	cp MuffleApp/Resources/AppIcon.icns $(APP_BUNDLE)/Contents/Resources/AppIcon.icns
	cp -R $(DRIVER_BUNDLE) $(APP_BUNDLE)/Contents/Resources/Muffle.driver
	codesign --force --deep --sign - $(APP_BUNDLE)
	@echo "Built $(APP_BUNDLE)"

driver:
	rm -rf $(DRIVER_BUNDLE)
	mkdir -p $(DRIVER_BUNDLE)/Contents/MacOS
	clang -bundle -O2 -Wall -Wextra \
		-mmacosx-version-min=14.0 \
		-framework CoreAudio \
		-framework CoreFoundation \
		MuffleDriver/MuffleDriver.c \
		shared/muffle_shm.c \
		-o $(DRIVER_BUNDLE)/Contents/MacOS/Muffle
	cp MuffleDriver/Info.plist $(DRIVER_BUNDLE)/Contents/Info.plist
	codesign --force --deep --sign - $(DRIVER_BUNDLE)
	@echo "Built $(DRIVER_BUNDLE)"

pkg: app driver
	bash scripts/build-pkg.sh

install-driver: driver
	bash scripts/install-driver.sh "$(CURDIR)/$(DRIVER_BUNDLE)"

uninstall-driver:
	bash scripts/uninstall-driver.sh

run: app
	open $(APP_BUNDLE)

clean:
	rm -rf build MuffleApp/.build rust-denoiser/target
