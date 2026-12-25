PROJECT = DiskMonster.xcodeproj
FLAGS = -project $(PROJECT) -scheme DiskMonster -derivedDataPath .build -destination 'platform=macOS,arch=$(shell uname -m)'
PRODUCT = .build/Build/Products/Release/Disk Monster.app
VERSION = 2.0.0

.PHONY: generate build test package dmg release
generate:
	xcodegen generate

build:
	xcodebuild $(FLAGS) -configuration Release build

test:
	xcodebuild $(FLAGS) -configuration Debug test

package: build
	mkdir -p build/$(VERSION)
	ditto "$(PRODUCT)" "build/$(VERSION)/Disk Monster.app"
	codesign --verify --strict "build/$(VERSION)/Disk Monster.app"
	ditto -c -k --keepParent "build/$(VERSION)/Disk Monster.app" build/$(VERSION)/DiskMonster.zip

dmg:
	chmod +x Scripts/release.sh
	VERSION=$(VERSION) ./Scripts/release.sh

release:
	chmod +x Scripts/release.sh
	VERSION=$(VERSION) ARCH_MODE=universal XCCONFIG=$(XCCONFIG) NOTARY_PROFILE=$(NOTARY_PROFILE) ./Scripts/release.sh
