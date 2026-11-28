# 0061. The Mac app is also on the Mac App Store, with one purchase across platforms

Date: 2026-11-28
Status: Accepted

## Context
Issue #337. The Mac app is distributed as a Developer ID `.dmg` on GitHub (decision 0038), and the iPad and iPhone app goes to testers through TestFlight (decision 0058). The owner wants the Mac app on the Mac App Store as well, from the same listing as the iOS app, so one purchase covers Mac, iPad and iPhone. Both targets already use the bundle identifier `com.kevinsimon.proof`, and the Mac app is sandboxed.

## Decision
- The Mac app is a macOS platform on the existing Proof app in App Store Connect. The shared bundle identifier makes it a Universal Purchase; no other identifier or setting is needed.
- `scripts/mac-app-store.sh` signs and uploads it the way `scripts/testflight.sh` does for iOS: the team and automatic signing are passed to `xcodebuild archive`, and the export uses the `app-store-connect` method and the `upload` destination. Xcode creates the certificates and the provisioning profile with `-allowProvisioningUpdates`. The script checks that the archived app is sandboxed before uploading.
- The Xcode project keeps signing ad hoc, as decisions 0038 and 0058 describe.
- The Mac Info.plist sets `ITSAppUsesNonExemptEncryption` to `NO`, as the iOS app's does.
- The Developer ID `.dmg` stays. `scripts/release.sh` is unchanged.

## Consequences
- A Mac can get Proof two ways: from the App Store, which updates it automatically, or from the `.dmg`, which the person updates by hand. Both have the same bundle identifier, so macOS treats them as the same app.
- The version and build number in `App/Version.xcconfig` apply to both the `.dmg` and the App Store build.
- Adding the macOS platform, uploading and submitting for review need the owner's Apple account and are the owner's steps, described in `docs/releasing.md`.
