# M9XDT MidlandPTT — independent repository

The canonical standalone Android and iOS integrations are now maintained at [M9XDT-MidlandPTT](https://github.com/Craig-M-M9XDT/M9XDT-MidlandPTT), GPL-3.0-only, credited to Craig M (M9XDT).

- [Android Kotlin library](https://github.com/Craig-M-M9XDT/M9XDT-MidlandPTT/tree/android)
- [iOS Swift package](https://github.com/Craig-M-M9XDT/M9XDT-MidlandPTT/tree/ios)
- [Copyright and provenance](https://github.com/Craig-M-M9XDT/M9XDT-MidlandPTT/blob/main/COPYRIGHT.md)

The earlier branches and notices below are retained as historical development references. This migration does not relicense upstream RCForb or revoke earlier permissions.

---

# Dedicated M9XDT Midland integration branches

The separately extracted integration is now maintained and offered under GPL-3.0-only in the following branches, with copyright and provenance notices crediting Craig M (M9XDT):

- [Master GPLv3 integration](https://github.com/Craig-M-M9XDT/RCForb-Midland-Dual-Mic/tree/midland/gpl3)
- [Standalone Android Kotlin library](https://github.com/Craig-M-M9XDT/RCForb-Midland-Dual-Mic/tree/midland/android)
- [Standalone iOS Swift package](https://github.com/Craig-M-M9XDT/RCForb-Midland-Dual-Mic/tree/midland/ios)

For closed-source integration, contact the project owner for separate permission covering rights actually held. This notice points to the new standalone distributions; it does not retroactively revoke any earlier permissions, alter upstream RCForb licensing, or relicense the entire application branch.

---

# Midland PTT developer integration (M9XDT)

Independent experimental implementation based on static analysis of CBTalk Android 2.3.3 and iOS 2.1.8. No original app binary or proprietary source is distributed. Physical tests are pending. No additional redistribution licence is asserted here; confirm applicable permissions with the author before incorporating into a commercial app.

## Android (for Ria / PocketSDR)
The canonical, compiled RCForb implementation lives in:
- [GAIA RFCOMM parser](../android/app/src/main/java/com/rcforb/android/MidlandGaiaProtocol.kt)
- [Bluetooth controller](../android/app/src/main/java/com/rcforb/android/MidlandPttController.kt)
- [Audio route controller](../android/app/src/main/java/com/rcforb/android/audio/MidlandAudioRoute.kt)

These three source files are independently usable with Android and Compose runtime, with host callbacks. The Android controller accepts start/stop and link/unlink callbacks. Supply the host app's actual PTT request function, enforce ownership, station connection, permissions, safe release, and check routed microphone before sending audio. The route controller uses Android 12+ communication audio. See [Android notes](../android/HARDWARE-PTT.md). Generic audio code remains host-specific; no claim of a drop-in AAR yet.

## iOS (for Marcus / SmartSDR)
[Swift package](MidlandPTT-Swift) contains GATT decoder and experimental CoreBluetooth transport. Add as a local package or copy to a dedicated package repo. Call scan(), select the actual device, inspect PTT notifications. onEdge and onInvalidated are diagnostic callbacks; the host MUST add explicit arming, a verified audio path, TX ownership, station connection and lifecycle interlocks before mapping them to RF. iOS audio session and remote-radio networking are separate work. Disconnect when the app goes inactive. The actual GAIA service UUID is deliberately not hard-coded; discover characteristics together in the same service. The GATT transport is untested on hardware.

## Protocol
Vendor 000A, register 4001, user action 0B, notification 4003. Normal events 4072 / 4073, reversed 4070 / 4071. GATT registration: 00 0A 40 01 0B. RFCOMM registration: FF 01 00 01 00 0A 40 01 0B. See tests for reconstructed vectors. Not live captures. 

### Swift hands-free audio diagnostic

MidlandAudio.swift adds optional iOS HFP discovery, explicit input selection, route checks and a local recording/playback test. Hosts must exclusively coordinate AVAudioSession ownership (stop their own audio first). This diagnostic deliberately does not send network audio or key PTT. CoreBluetooth peripheral identifiers and AVAudioSession port UIDs are not interchangeable. For integration into a live client, use a single shared audio session and validate input/output routes continuously during TX. Physical testing and licensing review remain necessary.
