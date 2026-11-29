# RCForb — iOS Port

Compose Multiplatform iOS scaffold. Targets iOS 16+ on iPhone and iPad
(arm64 device + arm64 simulator). Source-of-truth is `../android/` and the
spec at `../PORTING.md` §10.

## Status

Toolchain bootstrap. The Compose Multiplatform iOS framework builds, Xcode
embeds it, and the resulting `RCForb.app` launches a placeholder Compose
screen on the simulator and on device. Real functionality (login, lobby,
radio control, audio) hasn't been ported yet — the desktop port pattern of
"copy Kotlin source from `../android/`" needs platform actuals first
because iOS has no JVM:

| Subsystem | Android / Desktop | iOS replacement |
|---|---|---|
| Persistence | `java.util.prefs` / `SharedPreferences` | `NSUserDefaults` (iosMain actual) |
| Audio I/O | `javax.sound.sampled` / `AudioRecord` | `AVFAudio` engine + tap (iosMain actual) |
| libspeex | JNA / NDK JNI | `cinterop` against `libspeex.a` (built for iosArm64 + iosSimulatorArm64) |
| Sockets | `java.net.Socket` / `DatagramSocket` | `ktor-network` (multiplatform, just add to commonMain) |
| HTTP | `HttpURLConnection` | `ktor-client-darwin` |

These get added under `src/iosMain/kotlin/com/rcforb/` as `actual`s when
the corresponding `expect`s land in `src/commonMain/kotlin/com/rcforb/`.

## Layout

```
iOS/
├── build.gradle.kts          # KMP + Compose Multiplatform, iosArm64 + iosSimulatorArm64 targets
├── settings.gradle.kts
├── gradle.properties         # Includes kotlin.apple.xcodeCompatibility.nowarn for Xcode 26
├── gradlew + gradle/         # Wrapper
├── src/
│   ├── commonMain/kotlin/com/rcforb/App.kt           # Compose UI (currently placeholder)
│   └── iosMain/kotlin/com/rcforb/MainViewController.kt  # Bridges Compose to UIViewController
└── iosApp/
    ├── project.yml           # xcodegen spec
    ├── iosApp.xcodeproj      # Generated — regenerate via `cd iosApp && xcodegen`
    └── iosApp/
        ├── iOSApp.swift      # @main entry, hosts ContentView in WindowGroup
        ├── ContentView.swift # UIViewControllerRepresentable wrapping MainViewController()
        └── Info.plist        # NSMicrophoneUsageDescription + bundle identifiers
```

## Build prerequisites

- macOS host with Xcode 16+ (Xcode 26 also works — KMP warning silenced)
- JDK 17+ (Gradle uses it for KMP plugin)
- `xcodegen` (`brew install xcodegen`) to regenerate `iosApp.xcodeproj` from `project.yml`

## Run from source

### Xcode

```bash
open iOS/iosApp/iosApp.xcodeproj
# Select an iPhone simulator, click Run.
```

The pre-build phase invokes
`./gradlew embedAndSignAppleFrameworkForXcode` automatically.

### Command line (simulator smoke test)

```bash
cd iOS/iosApp
xcodebuild -project iosApp.xcodeproj \
  -scheme iosApp \
  -sdk iphonesimulator \
  -arch arm64 \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build
# Output: build/Debug-iphonesimulator/RCForb.app
```

To install + launch on a booted simulator:

```bash
xcrun simctl boot "iPhone 16"
xcrun simctl install booted build/Debug-iphonesimulator/RCForb.app
xcrun simctl launch booted com.rcforb.ios
```

## Distribution

iOS apps don't go on a GitHub release page like the desktop ports. The
realistic options:

| Path | Audience | Cost |
|---|---|---|
| **TestFlight** | Up to 10,000 external testers via invite link | Apple Developer Program ($99/yr) |
| **Ad-hoc IPA** | Up to 100 specific device UDIDs | Apple Developer Program ($99/yr) |
| **App Store** | Public | Apple Developer Program + review |
| Personal sideload via Xcode | Developer's own devices for 7 days | Free |

When ready, set `DEVELOPMENT_TEAM` in `project.yml`, regenerate the project,
archive in Xcode, distribute via TestFlight Connect.

## Project layout

See "Layout" above. The Kotlin code under `src/commonMain/` will eventually
mirror `../android/app/src/main/java/com/rcforb/android/` minus
android-specific imports — same UI, networking, protocol, models, services.
Audio/codec/persistence will be `expect`/`actual`-paired with the iosMain
implementations.

## Midland diagnostic milestone

The Midland tab uses the local Swift package under `../integrations/MidlandPTT-Swift`. Scan, explicitly select the microphone, and observe raw packets and PTT down/up; no remote TX is possible from the diagnostic. GATT service discovery and notification ordering remain experimental until a physical iPhone test. The original RCForb scaffold is retained; login, V7/V10 station connections, codec/audio and radio UI are not yet ported. The CI workflow builds a simulator artifact, not a signed device IPA.

## Login and lobby milestone

Native SwiftUI login/lobby now replaces the placeholder RCForb tab; the existing Compose scaffold remains in the project for future parity work. RCForbCore uses CryptoKit MD5 only for compatibility with the Android authentication protocol; the password is cleared from UI state after submission, the single hash remains only in memory until logout, and login uses HTTPS with redirects disabled. No credentials are saved. Public station metadata uses the exact HTTP endpoint in Android LobbyService, with a narrow ATS exception for online.remotehams.com only. It is unauthenticated metadata, not a trusted radio endpoint. The feed's HTTPS availability was not confirmed; do not use it to automatically connect to a station. The UI shows online stations, searching, refresh, station details and logout. Station connection, audio, radio commands and real RF PTT are deliberately not wired yet. Unit tests use synthetic station XML and authentication vectors; a live login needs a user's own account. No secrets are required for CI.

## Receive-only station networking milestone

Swift Network.framework transport ports V10 UDP and V7 dual-socket TCP from the Android reference, including initial UDP USERIN, data-flow fallback, V7 command translation, 64-byte session login, heartbeat/ping/IMA, fragmented TCP command and audio parsers, and timeout. Login commands are sent in ordered completion callbacks. The station detail page requires explicit confirmation because legacy station traffic is unencrypted and carries a reusable password hash; the HTTP public directory is not authenticated. Only connect to a trusted station. No arbitrary command interface, RF keying or frequency changes are implemented. Incoming audio is counted and surfaced to a future decoder callback, not played. Leaving the station screen or foreground closes the connection. Parser unit tests are synthetic; actual station interoperability is not verified. V10 fallback is limited to initial connection before login to avoid sending credentials to multiple transports after a response. Local disconnect is best-effort; no guarantee of server-side state cleanup.

## Native iOS build simplification

The shipping Xcode target now uses SwiftUI and the local Swift packages directly. The unused Compose Shared.framework dependency and Gradle prebuild phase were removed from that target; the original Kotlin Multiplatform scaffold remains available in source for future work. This reduces CI dependencies and build complexity. The simulator build still requires Xcode and does not produce a signed device IPA.

## Audio codec milestone

RCForbCore includes the Speex C source already bundled by Android (same narrowband configuration, decoder enhancement and multi-frame bitstream), with a new plain-C wrapper. Opus uses the pinned Copus SwiftPM product from alta/swift-opus (revision 6f3cb6bd3ffed1fe5f06d00a962d5c191a50daf8); inspect its upstream and bundled Opus licences before redistribution. Codec round-trip tests exercise raw mono 48 kHz Opus and two-frame 8 kHz Speex, upsampled to 48 kHz. Encoder primitives exist only for tests/future TX, not wired to any station. The iOS receive player uses AVAudioEngine with a bounded 240 ms queue, volume and route readout. Enable receive audio after connecting; choose the system Bluetooth output (A2DP where available). This does not yet select or verify Midland HFP microphone/speaker routing. Interruptions and engine configuration changes stop playback; reconnect or manually enable audio. No input recording or TX commands. Physical audio and live station interoperability remain unverified. Copus is an external build dependency and its submodule resolution must succeed in CI.

## Midland hands-free audio diagnostic

The reusable Swift package now includes MidlandAudio, an iOS AVAudioSession HFP selector and a local record/playback diagnostic. Pair the microphone in iOS Settings, open Midland, configure Bluetooth audio, and choose the corresponding HFP input. The test requires the selected input UID and matching HFP output name, checks signal level, and replays locally. Temporary audio is deleted after completion or cancellation. It does not correlate a BLE peripheral UUID with an HFP UID (iOS does not expose a portable association), so the user must confirm both belong to the same physical microphone. A successful local test is not a live radio audio test. The radio tab disconnects when left, so local diagnostic and radio playback are not intended to operate concurrently. TX remains disabled. Leaving the Midland tab, route loss or audio interruption cancels the test; leaving the foreground releases the audio session. This is source code pending CI and device testing.

## Radio state and tuning milestone

RadioSnapshot ports the Android RadioState and relevant ServerInfoState fields: VFO A/B, S-meter A/B, server radio-open/in-use/closed, buttons, dropdown lists and selections, sliders, meters, messages, status indicators and server TX permission/control bytes. The native radio panel displays server-confirmed values and supports explicit frequency entry/step tuning and server-advertised mode/filter selections only when a ready radio reports open and no TX indication. Other controls remain read-only; the server retains authority. No arbitrary command entry or actual PTT transmission exists yet. Radio-open gating is deliberately conservative and may need adaptation after testing real stations; no live station test yet. CI includes synthetic parser and control gating tests. A server grant is not independent proof of RF transmission.

## Experimental transmit milestone

Live HFP selection, microphone signal check and foreground PCM capture use a single AVAudioEngine for radio audio. Capture is explicitly started and discarded until a locally owned PTT has a server grant; microphone samples are converted to the selected codec rate and framed (V7 waits for RX-derived Speex frame count). The radio screen requires explicit experimental TX arming on an authorised dummy-load station, radio-open status, server TX permission and a live HFP route. Touch and Midland share an owner gate, server grant/revoke handling, 2-second grant timeout, 60-second maximum hold and route-loss disarm. The host must also configure a remote server TX timeout; loss of network cannot guarantee remote unkeying. No automatic arming, no background transmission. HFP and BLE identifiers cannot be directly correlated, so verify the physical device. The capture pipeline and grant handling are experimental and need device/server testing. No claim of completed hardware support. New unit tests cover ownership, timeout and V7 packet construction; device audio and network integration are not proven by these tests.
