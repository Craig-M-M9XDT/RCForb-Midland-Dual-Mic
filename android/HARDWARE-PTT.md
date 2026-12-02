# Android hardware PTT — Midland Dual Mike investigation

## Verified native Midland startup

Pair the DUAL MIKE, enable its Calls profile, and close CBTalk. **Connect Midland** is available on the login screen. The app waits for the Midland headset profile, opens classic RFCOMM, sends GAIA `0F2B 01`, follows with firmware query `0304`, and waits for a firmware reply and an accepted `4001 0B` subscription. **Enable PTT** stays disabled off-station.

The Galaxy J5 (Android 9) with Midland firmware 1.1.5 reported lower-button press `72` and release `73`. Closing the Bluetooth serial link while held cleared PTT and left it disarmed without a release packet. This verified local button handling. Station transmission and the audio route remain unverified.

## Earlier key-mapping investigation

Experimental foreground key-event mapping (Android 10+; older versions retain touchscreen PTT). This is **not confirmed native Midland support**. Midland's lower CBTalk PTT may use a proprietary Bluetooth command rather than an Android key. The upper CB PTT is not targeted.

## Try it
1. Pair the Dual Mike in Android Bluetooth settings and close CBTalk.
2. Sign in to RCForb (mapping is available in the lobby before connecting).
3. Select **Map PTT**, hold the lower CBTalk PTT for one second and release.
4. The app saves a mapping only if it sees an identifiable external input device and separate down/up edges at least 300 ms apart. Mapping does not transmit.
5. Connect to an authorized test station with a dummy load, grant microphone permission, and verify press, hold and release. Test focus loss, mic power-off, station disconnect, and the 60-second TX timeout. Clear removes the learned mapping.

The displayed TX state means requested, not independently verified RF transmission. The app uses the existing V7/V10 TX path; a server-side TX timeout remains important if the network fails. Android media sessions may not receive all Bluetooth media events. Synthetic/unattributed events deliberately do not key a radio.

## If learning fails
Run `adb logcat -s HardwarePTT PTT AudioBridge` while learning. If there are no relevant key events, enable Bluetooth HCI snoop logging in Android Developer Options, reconnect the mic, open CBTalk, press/hold/release the lower PTT three times with distinct hold durations, and collect an Android bug report. Share only the relevant sanitized Bluetooth trace (not the full bug report) for protocol analysis. HCI logs can contain private data. Disable logging afterward. Compare RFCOMM, GATT notifications and AVRCP messages to identify the actual PTT edges; don't assume a UUID or packet value.

## Audio
This phase retains the original Android AudioRecord MIC input and media playback routing. Pairing alone does not guarantee use of the Dual Mike mic capsule. Explicit Bluetooth communication routing (HFP/SCO or supported LE Audio), with a verified route and route-loss handling, is a separate integration and must be tested with the device. Do not treat this branch as a complete Midland audio implementation.

## Verification
Source changes only. No APK or hardware compatibility claim until Android build and on-device test succeed.

## CBTalk 2.3.3 static-analysis findings — experimental native RFCOMM path

APK SHA-256: 039e5207ff1756dce71d3939682fe2d1572bde9f15bcacf3819a06caa777ff8a.

DEX evidence (classes2.dex): `GaiaLayer.h` classifies DUALMIKE and CBTalk names into hardware type 1; `o1/a.h` registers event 0x0B with command 0x4001; `j2/a0.k` constructs RFCOMM header FF 01 flags length vendor 00 0A command big-endian; `q1/d.a` opens standard SPP UUID; `GaiaLayer.v` extracts [event, 0B, 40] by byte positions (wire payload 0B 40 event); `g2/m.onReceive` routes 0x72/0x73 to start/stop in default configuration, 0x70/0x71 in reverse configuration. BLE GAIA service also exists with 1101 command, 1102 response, 1103 data UUIDs in the d102 namespace, but is not implemented here.

Connect Midland uses the uniquely paired matching device and requests Android Bluetooth permission. Close CBTalk first. Diagnostic mode never keys: hold and release the digital PTT, select Normal/Reversed if needed, and confirm the expected pair appears. Explicitly Enable PTT only when connected to an authorized station using a dummy load. Disable or disconnect if audio is not correct. Connection loss, focus loss, pause and 60-second timeout release locally owned TX. Remote station timeout still required for network failure. No automatic pairing, automatic arming, BLE fallback or firmware changes.

This is independent code based on observed protocol behavior, not a copy of CBTalk source. No physical capture or Android build yet. Audio still follows the original route; verify actual microphone and speaker before real use. The native path is restricted to flag-free frames pending hardware validation. A standalone parser smoke test is in android/protocol-tests.

## Android audio and preview distribution

Android 12+ selects the matching paired Midland communication device (SCO or LE Audio), uses voice-communication streams, and checks the actual recording device before sending microphone audio. Unmatched or lost routes block TX and disarm Midland PTT. Android 8.0–11 now attempt legacy SCO/HFP with explicit SCO-connected state and unique matching input/output endpoints. API 26–27 match exact Midland device names because the audio port address is unavailable until API 28. Unverified routes block TX. Disconnect other headsets, enable Calls for Midland. Generic key learning still requires Android 10; native GAIA RFCOMM is independent. Physical validation pending. Pair the device and enable its Calls profile. The original generic Mic Test is disabled while the dedicated Midland route is selected; use a dummy-load station for the first end-to-end check. Android route selection is not proof of actual physical speaker/mic behavior. Native Midland controls are foreground-only.

The preview application ID is com.rcforb.android.midland, distinct from upstream. GitHub Actions builds and tests an Android debug-signed APK and verifies its signature before publishing the APK and SHA-256 as a prerelease under Releases. Fork Actions may require enabling in the GitHub Actions tab. The CI debug signing key is ephemeral, so an upgrade may require uninstalling the prior preview (which clears app data). A persistent release-signing key is required before stable distribution. Hardware validation is outstanding.

The app requests microphone and nearby-device permissions together before establishing the native connection. Touchscreen PTT is disabled while the native Midland link is connected to avoid competing ownership. CI uses the hosted runner's installed SDK manager directly rather than the obsolete Android setup action.

## Small-screen / wired radio preview
Auto, portrait and landscape orientation are persisted. A compact radio and lobby layout is used below 720dp width or very short radio screens. It retains VFO, S-meter, mode/filter, volume and foreground hold-to-talk; advanced panels are still in the wide layout. Select Mic input to choose a wired/USB or OEM-reported built-in microphone, then verify the actual recording route. The wired PTT learning option explicitly permits nonvirtual internal key events with a real scan code and excludes basic system keys, including volume. Learn a held down/up pair before testing with a dummy load; OEM broadcast-only PTT is not implemented. Some Anysecu N60 variants run Android 7, below this app's API 26 floor. No physical N60 test yet.

## Appearance and private networks
Default shell palette uses the exact FRControlCompanion Aether.xaml core RGB values. Other palettes: dark, light, sci-fi, cyberpunk and original olive, plus custom accent. Some legacy LCD elements remain fixed-colour. Private/VPN station entry accepts host, command port and audio port, and skips public directory presence tracking for manual endpoints. Connect the OS-managed Tailscale VPN first; this does not bundle a VPN or verify tunnel encryption. No credentials are sent until explicit connect, and the chosen endpoint must be trusted. Existing protocol is unencrypted outside VPN. TCP connect has a bounded 4-second timeout per socket and closes partially opened sockets; monotonic time is used for heartbeat expiration and UDP receive reuses the packet object. These are targeted improvements, not benchmarked latency gains. No direct/relay detection or actual waveform diagnostic yet.
