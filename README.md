# M9XDT RemoteLink — RCForb-compatible client

Independent development by Craig M (M9XDT), building on the original RCForb multi-platform client by Ramon E. Tristani. Connect to compatible RemoteHams stations. Experimental Android and native iOS clients; hardware and live station validation remain outstanding. Not an official RemoteHams or Midland product.

## Downloads and builds

- [Android preview releases](https://github.com/Craig-M-M9XDT/RCForb-Midland-Dual-Mic/releases)
- [Android and iOS build results](https://github.com/Craig-M-M9XDT/RCForb-Midland-Dual-Mic/actions)
- [Independent Midland integration project](https://github.com/Craig-M-M9XDT/M9XDT-MidlandPTT)

Android 8.0+ preview builds include Midland RFCOMM PTT, legacy SCO/modern audio routing, portrait and landscape settings, wired microphone selection, experimental wired PTT learning, skins and private/VPN station endpoints. Use an existing OS VPN for private Tailscale access; no embedded VPN engine is included.

The native SwiftUI iOS client includes login/lobby, V7/V10 transport, Opus/Speex audio, radio controls, Midland GATT and experimental TX. CI has built simulator artifacts; a signed physical-device IPA is not yet available. The original desktop ports remain in the source tree but are not newly validated by the mobile CI.

## Development

For Codex and other contributors, start with [AGENTS.md](AGENTS.md) and [DEVELOPMENT-HANDOVER.md](DEVELOPMENT-HANDOVER.md).

`main` is the intended independent development baseline. Historical branches and commit attribution are preserved. Build workflows use this repository, not an upstream checkout.

Android: `cd android && bash gradlew :app:testDebugUnitTest :app:assembleDebug`.

iOS: `swift test --package-path integrations/MidlandPTT-Swift` and `swift test --package-path iOS/RCForbCore` on macOS. Open `iOS/iosApp/iosApp.xcodeproj` in Xcode. The native target is SwiftUI; the earlier Kotlin scaffold remains for reference.

See [Android hardware PTT notes](android/HARDWARE-PTT.md), [iOS notes](iOS/README.md), and [developer integration links](integrations/README.md).

## Attribution and licensing

Original RCForb client: Ramon E. Tristani (raytristani@gmail.com), original repository [raytristani/RCForb](https://github.com/raytristani/RCForb). Its original README declares MIT; the original README is retained in [UPSTREAM-README.md](UPSTREAM-README.md). Preserve original copyright and applicable licence notices. A full upstream licence confirmation and third-party notice audit remain outstanding before commercial distribution.

M9XDT Midland integration is separately distributed under GPL-3.0-only in its own repository, with the relevant M9XDT attribution and provenance. This README does not relicense upstream code or declare the entire mixed-source application GPL or MIT. Third-party code retains its own terms. See the integration repository for licensing and separate permissions.

Test transmission only with authorized station access, verified audio routing and a dummy load initially. Configure a server-side TX timeout. No hardware compatibility guarantee.
