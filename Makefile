PROJECT := PersonPhotos.xcodeproj
SCHEME := PersonPhotos
CONFIGURATION := Debug
DERIVED_DATA := .build/DerivedData
APP := $(DERIVED_DATA)/Build/Products/$(CONFIGURATION)/PersonPhotos.app

.DEFAULT_GOAL := run
.PHONY: run build open

# 增量编译并启动应用。
run: build
	open "$(APP)"

# 编译应用；Xcode 仅重新处理发生变化的源文件。
build:
	xcodebuild \
		-project "$(PROJECT)" \
		-scheme "$(SCHEME)" \
		-configuration "$(CONFIGURATION)" \
		-derivedDataPath "$(DERIVED_DATA)" \
		CODE_SIGNING_ALLOWED=NO \
		build

# 启动已经编译好的应用，不触发编译。
open:
	open "$(APP)"
