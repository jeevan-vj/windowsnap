# Keep local checks independent of release builds and each other.
unexport WINDOWSNAP_APP_STORE WINDOWSNAP_SPARKLE
PACKAGE := --package-path WindowSnap --manifest-cache none
DEFAULT_BUILD := $(PACKAGE) --scratch-path "$(CURDIR)/.build/check/default"
SWIFT_INPUTS := WindowSnap/Package.swift WindowSnap/Sources WindowSnap/WindowSnap \
	WindowSnap/Tests WindowSnap/WindowSnapVirtualCameraExtension

.NOTPARALLEL:
.PHONY: check docs-guard release-policy lint format-check swiftlint build release-build \
	test test-app-store strict-concurrency update-concurrency-baseline

check: docs-guard release-policy lint build release-build test test-app-store strict-concurrency

docs-guard:
	bash scripts/check-docs.sh

release-policy:
	GIT_CONFIG_GLOBAL=/dev/null bash WindowSnap/Tests/release_pipeline_test.sh

lint: format-check swiftlint

format-check:
	bash scripts/swift-tool.sh swiftformat $(SWIFT_INPUTS) --config .swiftformat --lint --cache ignore

swiftlint:
	bash scripts/swift-tool.sh swiftlint lint --config .swiftlint.yml --strict --no-cache --quiet $(SWIFT_INPUTS)

build:
	swift build $(DEFAULT_BUILD) -c debug

release-build:
	swift build $(DEFAULT_BUILD) -c release

test:
	swift test $(DEFAULT_BUILD) --parallel

test-app-store:
	WINDOWSNAP_APP_STORE=1 swift test $(PACKAGE) --scratch-path "$(CURDIR)/.build/check/app-store" --parallel

strict-concurrency:
	bash scripts/check-concurrency.sh

update-concurrency-baseline:
	bash scripts/check-concurrency.sh --update
