#!/bin/bash
#
# Builds an unsigned iTorrent IPA for SideStore on this Mac.
# Same steps as .github/workflows/sidestore-build.yml.
#
# Needs: Xcode 27 (from the App Store, opened once) and Homebrew.
# Usage:  ./scripts/build-sidestore-ipa.sh
# Result: build/iTorrent-SideStore.ipa
#
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
BUILD="$ROOT/build"

step() { printf '\n==> %s\n' "$1"; }
fail() { printf '\nError: %s\n' "$1" >&2; exit 1; }

step "Checking tools"
command -v xcodebuild >/dev/null || fail "Xcode is not installed. Install Xcode 27 from the App Store and open it once."
XCODE_VERSION=$(xcodebuild -version | sed -n 1p)
echo "$XCODE_VERSION"
case "$XCODE_VERSION" in
    "Xcode 27"*|"Xcode 28"*) ;;
    *) fail "This project needs Xcode 27 or newer (found: $XCODE_VERSION). If it's installed, run: sudo xcode-select -s /Applications/Xcode.app" ;;
esac
command -v brew >/dev/null || fail "Homebrew is not installed. See https://brew.sh"
brew list boost >/dev/null 2>&1 || brew install boost
command -v cmake >/dev/null || brew install cmake

step "Updating submodules"
git submodule sync --recursive
git submodule update --init --recursive

step "Preparing libtorrent"
# Takes a while the first time; reused afterwards.
if [ ! -d Submodules/LibTorrent-Swift/libtorrent-build ]; then
    ./Submodules/LibTorrent-Swift/make.sh
else
    echo "Already prepared (delete Submodules/LibTorrent-Swift/libtorrent-build to redo it)"
fi

step "Firebase placeholder"
PLIST=iTorrent/Core/Assets/GoogleService-Info.plist
if [ ! -f "$PLIST" ]; then
    # The project expects the file; Firebase is turned off in this build
    # (NO_FIREBASE), so it is never read. API_KEY must be 39 characters.
    cat > "$PLIST" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>API_KEY</key>
	<string>AIzaSyA00000000000000000000000000000000</string>
	<key>GCM_SENDER_ID</key>
	<string>000000000000</string>
	<key>PLIST_VERSION</key>
	<string>1</string>
	<key>BUNDLE_ID</key>
	<string>com.xitrix.iTorrent2</string>
	<key>PROJECT_ID</key>
	<string>itorrent-sidestore</string>
	<key>STORAGE_BUCKET</key>
	<string>itorrent-sidestore.appspot.com</string>
	<key>IS_ADS_ENABLED</key>
	<false/>
	<key>IS_ANALYTICS_ENABLED</key>
	<false/>
	<key>IS_APPINVITE_ENABLED</key>
	<false/>
	<key>IS_GCM_ENABLED</key>
	<false/>
	<key>IS_SIGNIN_ENABLED</key>
	<false/>
	<key>GOOGLE_APP_ID</key>
	<string>1:000000000000:ios:0000000000000000000000</string>
</dict>
</plist>
EOF
    echo "Created $PLIST"
else
    echo "Already there"
fi

step "Building (unsigned)"
mkdir -p "$BUILD"
rm -rf "$BUILD/itorrent.xcarchive"
set -o pipefail
xcodebuild \
    -workspace iTorrent.xcworkspace \
    -scheme "iTorrent" \
    -archivePath "$BUILD/itorrent.xcarchive" \
    -derivedDataPath "$BUILD/DerivedData" \
    -clonedSourcePackagesDirPath "$BUILD/SourcePackages" \
    -onlyUsePackageVersionsFromResolvedFile \
    -sdk iphoneos \
    -configuration Release \
    -destination generic/platform=iOS \
    -skipMacroValidation \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) NO_FIREBASE' \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    DEVELOPMENT_TEAM="" \
    archive 2>&1 | tee "$BUILD/build.log" | grep -E "error:|warning: unable|\*\* ARCHIVE" || true
grep -q "ARCHIVE SUCCEEDED" "$BUILD/build.log" || fail "Build failed. Full log: $BUILD/build.log (errors: grep 'error:' $BUILD/build.log)"

step "Packaging IPA"
APP="$BUILD/itorrent.xcarchive/Products/Applications/iTorrent.app"
[ -d "$APP" ] || fail "iTorrent.app not found in the archive"

# Ad-hoc sign with the app group entitlement, so SideStore knows which
# capabilities to register when it re-signs the app.
ENT="$BUILD/entitlements.plist"
cat > "$ENT" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.itorrent.life-activity</string>
	</array>
</dict>
</plist>
EOF

find "$APP" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' item; do
    codesign --force --sign - --timestamp=none "$item"
done
find "$APP/PlugIns" -maxdepth 1 -name '*.appex' -print0 2>/dev/null | while IFS= read -r -d '' ext; do
    codesign --force --sign - --timestamp=none --entitlements "$ENT" "$ext"
done
codesign --force --sign - --timestamp=none --entitlements "$ENT" "$APP"

rm -rf "$BUILD/ipa" "$BUILD/iTorrent-SideStore.ipa"
mkdir -p "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
(cd "$BUILD/ipa" && zip -qry "$BUILD/iTorrent-SideStore.ipa" Payload)
rm -rf "$BUILD/ipa"

step "Done"
ls -lh "$BUILD/iTorrent-SideStore.ipa"
echo "Install it with SideStore. (AirDrop it to the iPhone, or open it from Files.)"
