PROJECT := PersonPhotos.xcodeproj
SCHEME := PersonPhotos
CONFIGURATION := Debug
DERIVED_DATA := .build/DerivedData
APP := $(DERIVED_DATA)/Build/Products/$(CONFIGURATION)/PersonPhotos.app

.DEFAULT_GOAL := run
.PHONY: run build open ios ios-run clean

# 增量编译并启动 macOS 应用。
run: build
	open "$(APP)"

# 编译 macOS 应用；Xcode 仅重新处理发生变化的源文件。
build:
	xcodebuild \
		-project "$(PROJECT)" \
		-scheme "$(SCHEME)" \
		-configuration "$(CONFIGURATION)" \
		-derivedDataPath "$(DERIVED_DATA)" \
		-destination "platform=macOS" \
		CODE_SIGNING_ALLOWED=NO \
		build

# 启动已经编译好的 macOS 应用，不触发编译。
open:
	open "$(APP)"

# 编译 iOS 模拟器版本，并安装启动到当前已开机的模拟器。
ios:
	xcodebuild \
		-project "$(PROJECT)" \
		-scheme "$(SCHEME)" \
		-configuration "$(CONFIGURATION)" \
		-derivedDataPath "$(DERIVED_DATA)" \
		-destination "generic/platform=iOS Simulator" \
		CODE_SIGNING_ALLOWED=NO \
		build

# 在 iPhone 模拟器里跑起来（自动开机、安装并启动）。
ios-run: ios
	xcrun simctl boot "iPhone 18 Pro" 2>/dev/null || true
	open -a Simulator
	xcrun simctl install booted "$(DERIVED_DATA)/Build/Products/$(CONFIGURATION)-iphonesimulator/PersonPhotos.app"
	xcrun simctl launch booted com.dbh.PersonPhotos

# 清空构建缓存。
clean:
	rm -rf .build
