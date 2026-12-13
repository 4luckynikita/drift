SHELL := /bin/bash

DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

.DEFAULT_GOAL := build

.PHONY: build clean format lint package release test verify

build:
	./Scripts/build-app.sh

test:
	"$(DEVELOPER_DIR)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift" test --parallel

verify: build
	MOTIONPAPER_SKIP_TESTS=1 ./Scripts/verify.sh

package release:
	./Scripts/package-release.sh $(VERSION)

lint:
	"$(DEVELOPER_DIR)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format" lint --configuration .swift-format --recursive --parallel --strict Sources Tests
	@for script in Scripts/*.sh; do /bin/bash -n "$$script"; done

format:
	"$(DEVELOPER_DIR)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format" format --configuration .swift-format --in-place --recursive --parallel Sources Tests

clean:
	/bin/rm -rf -- "$(CURDIR)/build" "$(CURDIR)/.build"
