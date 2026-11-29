# M9XDT Midland PTT — iOS
Standalone Swift Package, GPL-3.0-only. See COPYRIGHT.md and LICENSE. Original project: Craig M (M9XDT), 29 November 2026.

Swift 5.9+, iOS 16+, macOS 13+ for package tests. Run swift test on macOS or add a local checkout as a Swift package in Xcode. Host Info.plist requires NSBluetoothAlwaysUsageDescription and NSMicrophoneUsageDescription.

MidlandGAIA decodes GATT; MidlandBluetooth discovers and subscribes, then reports PTT edges and invalidation. MidlandAudio selects HFP and provides local record/playback only. Host owns its live audio session, must verify the physical input/output and use foreground arming, station authorization, server grant, PTT ownership and automatic release/timeouts. BLE UUID and HFP UID cannot be assumed identical. No radio networking or RF commands included. Hardware validation pending.

Register 00 0A 40 01 0B; notification 00 0A 40 03 0B 40 event; normal 72/73, reversed 70/71. See source for characteristic UUIDs. Static research, not live captures.

For proprietary distribution request separate permission. GPL alone does not allow proprietary linking; check App Store terms before distribution.
