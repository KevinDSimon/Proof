#!/bin/zsh
# Builds the Mac app for the Mac App Store: archives the Release build, signs
# it for App Store distribution with the owner's team, and uploads it to App
# Store Connect, where it goes to TestFlight for Mac and, once submitted, to
# App Review (docs/releasing.md). The Developer ID .dmg is scripts/release.sh.
#
# Needs, once per Mac (see docs/releasing.md):
#   - Xcode signed in to the owner's Apple Developer account
#   - the macOS platform added to the Proof app in App Store Connect, which
#     shares the bundle identifier com.kevinsimon.proof with the iOS app
#
# Xcode creates the Apple Distribution and Mac Installer Distribution
# certificates and the provisioning profile the first time, through
# -allowProvisioningUpdates.
#
# Usage: scripts/mac-app-store.sh

set -euo pipefail

if (( $# > 0 )); then
  echo "Usage: scripts/mac-app-store.sh" >&2
  exit 64
fi

root=${0:A:h:h}
cd "$root"

team=${TEAM_ID:-XQV2DS499B}
version=$(sed -n 's/^MARKETING_VERSION *= *//p' App/Version.xcconfig)
build=$(sed -n 's/^CURRENT_PROJECT_VERSION *= *//p' App/Version.xcconfig)
out=build/mac-app-store
archive=$out/Proof.xcarchive

fail() { echo "error: $*" >&2; exit 1; }
step() { echo "\n==> $*"; }

step "Checking prerequisites for Proof for Mac App Store $version ($build)"

[[ -n "$version" && -n "$build" ]] || fail "App/Version.xcconfig has no MARKETING_VERSION or CURRENT_PROJECT_VERSION."

if [[ -n "$(git status --porcelain)" ]]; then
  fail "The working tree has uncommitted changes. Build from a clean checkout of main."
fi

rm -rf "$out"
mkdir -p "$out"

# The Xcode project keeps signing ad hoc so anyone can build it without a
# developer team; only this script signs for App Store Connect.
# iCloud (#345) needs a Mac App Development profile, which Apple makes only for
# a team with a registered Mac, so the archive registers this one.
# PROOF_MAC_ENTITLEMENTS is read only by the Mac app target; setting
# CODE_SIGN_ENTITLEMENTS here would reach the package's resource bundles too.
step "Archiving the Release build"
xcodebuild archive \
  -project App/Proof.xcodeproj \
  -scheme Proof \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$archive" \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_IDENTITY="Apple Development" \
  DEVELOPMENT_TEAM="$team" \
  PROOF_MAC_ENTITLEMENTS=Proof/ProofAppStore.entitlements \
  | grep -E '^(\*\*|error:|warning: .*sign)' || true
[[ -d "$archive" ]] || fail "The archive failed. Run the xcodebuild command above without the filter to see why."

app=$archive/Products/Applications/Proof.app

# The Swift packages' resource bundles hold no code, but the archive signs them
# with the development identity, and the export re-signs only the app around
# them. App Store Connect then rejects the build (error 90284). Unsigned, they
# are sealed as resources of the app when the export signs it.
for bundle in "$app"/Contents/Resources/*.bundle(N); do
  rm -rf "$bundle/Contents/_CodeSignature"
done

# App Review rejects a Mac app without the sandbox, so check before uploading.
entitlements=$(codesign --display --entitlements - --xml "$app" 2>/dev/null)
[[ "$entitlements" == *com.apple.security.app-sandbox* ]] || fail "The archived app isn't sandboxed."
# Linked photos' edits sync through Proof's iCloud container only in this build
# (#345): iCloud needs a provisioning profile, which local and Developer ID
# builds don't have.
[[ "$entitlements" == *iCloud.com.kevinsimon.proof* ]] || fail "The archived app doesn't have Proof's iCloud container."

# The build number comes from App/Version.xcconfig, so Xcode isn't allowed to
# change it. App Store Connect refuses a macOS build number it has already seen.
step "Uploading to App Store Connect"
cat > "$out/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>upload</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$team</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF
upload_log=$out/upload.log
xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportPath "$out/export" \
  -exportOptionsPlist "$out/ExportOptions.plist" \
  -allowProvisioningUpdates \
  > "$upload_log" 2>&1 \
  || { grep -E 'error' "$upload_log" >&2 || true; fail "The upload failed. $upload_log has the whole output."; }

step "Uploaded Proof $version ($build) for macOS. App Store Connect processes it for a few minutes before it appears in TestFlight."
