PROJECT = DiskMonster.xcodeproj
FLAGS = -project $(PROJECT) -scheme DiskMonster -derivedDataPath .build -destination 'platform=macOS,arch=$(shell uname -m)'
PRODUCT = .build/Build/Products/Release/Disk Monster.app

.PHONY: build test package
build:
	xcodebuild $(FLAGS) -configuration Release build

test:
	xcodebuild $(FLAGS) -configuration Debug test

package: build
	mkdir -p build/1.9.1
	ditto "$(PRODUCT)" "build/1.9.1/Disk Monster.app"
	codesign --verify --strict "build/1.9.1/Disk Monster.app"
	ditto -c -k --keepParent "build/1.9.1/Disk Monster.app" build/1.9.1/DiskMonster.zip
