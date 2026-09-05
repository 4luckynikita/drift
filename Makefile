SHELL := /bin/bash

DEVELOPER_DIR ?= $(shell if [[ -x /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift ]]; then printf '%s' /Applications/Xcode.app/Contents/Developer; else /usr/bin/xcode-select -p; fi)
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
	@paths=(); \
	for path in Sources Tests; do \
		if [[ -d "$$path" ]]; then paths+=("$$path"); fi; \
	done; \
	if (( $${#paths[@]} > 0 )); then \
		"$(DEVELOPER_DIR)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format" lint --configuration .swift-format --recursive --parallel --strict "$${paths[@]}"; \
	else \
		printf 'No Swift source directories are present yet.\n'; \
	fi
	@for script in Scripts/*.sh; do /bin/bash -n "$$script"; done

format:
	@paths=(); \
	for path in Sources Tests; do \
		if [[ -d "$$path" ]]; then paths+=("$$path"); fi; \
	done; \
	if (( $${#paths[@]} > 0 )); then \
		"$(DEVELOPER_DIR)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format" format --configuration .swift-format --in-place --recursive --parallel "$${paths[@]}"; \
	else \
		printf 'No Swift source directories are present yet.\n'; \
	fi

clean:
	./Scripts/with-output-lock.sh /bin/rm -rf -- "$(CURDIR)/build" "$(CURDIR)/.build"
