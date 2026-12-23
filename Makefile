# The macOS app lives in macos/ (XcodeGen spec: macos/project.yml); build output goes to build/.
APP = $(HOME)/Applications/Folio.app
BUILT = build/Build/Products/Release/Folio.app
# Optional: export DEVELOPMENT_TEAM=<your team ID> to sign with your Apple Development identity.
SIGN = $(if $(DEVELOPMENT_TEAM),CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM))
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

build:
	xcodegen generate --quiet --spec macos/project.yml
	xcodebuild -project macos/Folio.xcodeproj -scheme Folio -configuration Release -derivedDataPath build -quiet $(SIGN)

install: build install-built

# Copies the last build to ~/Applications and symlinks it into /Applications. `make release` runs this too.
install-built:
	pkill -x Folio || true
	rm -rf "$(APP)" && mkdir -p "$(HOME)/Applications"
	cp -R "$(BUILT)" "$(APP)"
	ln -sfn "$(APP)" /Applications/Folio.app
	$(LSREGISTER) -f "$(APP)"

# Try a change without installing: quits any running Folio, then opens FILE in the fresh build.
FILE ?= docs/samples/field-notes.md
run: build
	pkill -x Folio || true
	for i in $$(seq 50); do pgrep -x Folio >/dev/null || break; sleep 0.1; done
	open -a "$(CURDIR)/$(BUILT)" "$(FILE)" --args -ApplePersistenceIgnoreState YES # just FILE, not last session's windows

test:
	xcodegen generate --quiet --spec macos/project.yml
	xcodebuild test -project macos/Folio.xcodeproj -scheme Folio -derivedDataPath build -quiet $(SIGN)

# Signed, notarized download on GitHub Releases: `make release VERSION=1.0`, from a clean, pushed main (the tag is
# made on the remote's main). Needs DEVELOPMENT_TEAM, a Developer ID Application certificate, notary credentials
# stored once with `xcrun notarytool store-credentials reel-notary --apple-id <email> --team-id <team>` (shared with
# Reel), and the umate account in gh, used for the upload without switching the active gh account.
release:
	@test -n "$(VERSION)" -a -n "$(DEVELOPMENT_TEAM)" || { echo "usage: DEVELOPMENT_TEAM=<team> make release VERSION=1.0"; exit 1; }
	rm -rf "$(BUILT)" # macOS won't let Xcode write into the last release's notarized app
	xcodegen generate --quiet --spec macos/project.yml
	xcodebuild -project macos/Folio.xcodeproj -scheme Folio -configuration Release -derivedDataPath build -quiet \
		CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM) OTHER_CODE_SIGN_FLAGS=--timestamp CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
		MARKETING_VERSION=$(VERSION) CURRENT_PROJECT_VERSION=$(VERSION)
	# Xcode leaves Sparkle's helpers with Sparkle's signature; notarization needs ours, inside-out, with timestamps.
	for p in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do \
		codesign -f -s "Developer ID Application" -o runtime --timestamp --preserve-metadata=entitlements "$(BUILT)/Contents/Frameworks/Sparkle.framework/Versions/B/$$p" || exit 1; done
	codesign -f -s "Developer ID Application" -o runtime --timestamp "$(BUILT)/Contents/Frameworks/Sparkle.framework"
	codesign -f -s "Developer ID Application" -o runtime --timestamp --preserve-metadata=entitlements "$(BUILT)"
	# One notarization: Apple's ticket for the disk image covers the app inside, so both get stapled.
	$(MAKE) dmg
	codesign -f -s "Developer ID Application" --timestamp build/Folio.dmg
	xcrun notarytool submit build/Folio.dmg --keychain-profile reel-notary --wait
	xcrun stapler staple build/Folio.dmg # fails unless Apple accepted the upload
	xcrun stapler staple "$(BUILT)"
	# The website links to Folio.dmg; Sparkle updates installed apps from the zip.
	rm -f build/Folio-$(VERSION).zip && ditto -c -k --keepParent "$(BUILT)" build/Folio-$(VERSION).zip
	GH_TOKEN=$$(gh auth token --user umate) gh release create v$(VERSION) build/Folio.dmg build/Folio-$(VERSION).zip --repo umate/folio --title "Folio $(VERSION)" --generate-notes
	# Sparkle feed: point installed apps at this zip, signed with the EdDSA key in the login Keychain.
	rm -rf build/updates && mkdir -p build/updates && cp build/Folio-$(VERSION).zip build/updates/
	build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast build/updates --download-url-prefix https://github.com/umate/folio/releases/download/v$(VERSION)/
	cp build/updates/appcast.xml website/appcast.xml
	git add website/appcast.xml && git commit -m "appcast: Folio $(VERSION)" && git push origin main
	$(MAKE) install-built

# Wraps the last build in the installer window (macos/dmg/settings.py). Needs uv. `make release` signs and notarizes it.
dmg:
	rm -f build/Folio.dmg
	uvx dmgbuild@2.0.0 -s macos/dmg/settings.py Folio build/Folio.dmg

# Re-renders the installer window background from macos/dmg/background.html, at 1x and 2x.
CHROME = /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
dmg-background:
	cd macos/dmg && for s in 1 2; do "$(CHROME)" --headless --disable-gpu --hide-scrollbars --window-size=660,400 \
		--force-device-scale-factor=$$s --screenshot="$$PWD/background$$([ $$s = 2 ] && echo @2x).png" "file://$$PWD/background.html" || exit 1; done

.PHONY: build install install-built run test release dmg dmg-background site

# Landing page: static files in website/, served by Cloudflare Workers (wrangler.jsonc). Pushes to main deploy it
# once the Worker is connected to the repo in the Cloudflare dashboard; this deploys by hand. First run asks you to log in.
site:
	npx wrangler deploy
