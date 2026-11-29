# AGENTS.md — M9XDT RemoteLink

## Project and working agreement
Independent RCForb-compatible radio client maintained by Craig M (M9XDT). Read DEVELOPMENT-HANDOVER.md and iOS/RX-TEST-NOTES.md before changes. Work on main (or a task branch based on its current tip), not stale develop or feature branches. Check git status and preserve unrelated changes. Keep changes small, review diffs, and report actual tests and unresolved issues. Never describe a compiled binary as hardware-tested. Never claim a download is available without verifying its exact artifact and commit.

## Priorities
1. Diagnose Midland Dual Mike registration rejection using physical evidence and the original CBTalk initialisation sequence; no random command guessing.
2. Stabilise receive audio and independently establish phone-mic TX.
3. Complete native iOS screen and feature parity with Android.
4. Keep the reusable Midland library synchronized with its independent repository (separate commits, preserve GPL-3.0-only notices there).
5. Make builds and distribution reproducible.

## Architecture
- android/app: Kotlin/Compose, min API 26, Gradle; existing working baseline for protocol and screens.
- iOS/iosApp: native SwiftUI, iOS 16+, scheme iosApp. Do not revive the old Compose scaffold.
- iOS/RCForbCore: Swift package for authentication, station directory, V7/V10 transport, state, codec and audio pipeline.
- integrations/MidlandPTT-Swift: local Swift package used by the app. Canonical reusable library: https://github.com/Craig-M-M9XDT/M9XDT-MidlandPTT.
- Existing Android features must not regress. Use Flex Companion palette as default. Support phone portrait and landscape/tablet/car-console widths.

## Testing and safety
Android: from android, bash gradlew :app:testDebugUnitTest :app:assembleDebug.
macOS: swift test --package-path integrations/MidlandPTT-Swift; swift test --package-path iOS/RCForbCore.
Use .github/workflows/ios-midland.yml for simulator and real ARM64 iOS build (macos-15). Windows cannot compile or sign iOS with Xcode. No Apple signing secrets in Git. See handover for artifact verification.
Preserve local PTT ownership, explicit arming, station authorization, verified mic route, server grant, grant/hold timeouts, immediate release on route/connection/focus loss, and server-side timeout. No RF tests without authorized station and dummy load. Never turn a polling diagnostic into live TX without proven fresh edges and lost-release tests. Do not send proprietary firmware, app binaries, account credentials, hashes or private device identifiers to GitHub.
Keep original RCForb authorship, applicable third-party notices, and independent Midland GPL terms. Do not assert a whole-app license without audit. No claim of endorsement. No destructive repository changes, forced pushes or signing credential requests.
