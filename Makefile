# The macOS app lives in macos/ (XcodeGen spec: macos/project.yml); build output goes to build/.
APP = $(HOME)/Applications/Folio.app
BUILT = build/Build/Products/Release/Folio.app
# Optional: export DEVELOPMENT_TEAM=<your team ID> to sign with your Apple Development identity.
SIGN = $(if $(DEVELOPMENT_TEAM),CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM))
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

build:
	xcodegen generate --quiet --spec macos/project.yml
	xcodebuild -project macos/Folio.xcodeproj -scheme Folio -configuration Release -derivedDataPath build -quiet $(SIGN)

install: build
	pkill -x Folio || true
	rm -rf "$(APP)" && mkdir -p "$(HOME)/Applications"
	cp -R "$(BUILT)" "$(APP)"
	$(LSREGISTER) -f "$(APP)"

test:
	xcodegen generate --quiet --spec macos/project.yml
	xcodebuild test -project macos/Folio.xcodeproj -scheme Folio -derivedDataPath build -quiet -skip-testing:FolioUITests $(SIGN)

# Drives the real app (keys, mouse). Needs automation mode once: sudo automationmodetool enable-automationmode-without-authentication
uitest:
	xcodegen generate --quiet --spec macos/project.yml
	xcodebuild test -project macos/Folio.xcodeproj -scheme Folio -derivedDataPath build -quiet -only-testing:FolioUITests $(SIGN)

.PHONY: build install test uitest
