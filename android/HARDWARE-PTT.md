# Android hardware PTT — Midland Dual Mike investigation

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
