# M9XDT Midland PTT — Android
Standalone Kotlin library for Midland Dual Mike integration. GPL-3.0-only. See COPYRIGHT.md and LICENSE. Original project: Craig M (M9XDT), 29 November 2026.

Build with JDK 17, Gradle 8.9 and Android SDK 35: `gradle :midland:testDebugUnitTest :midland:assembleDebug`. Min API 26. Compose runtime is used for observable state. Import com.m9xdt.midland and com.m9xdt.midland.audio. No RCForb networking, codecs or credentials included.

Pair one Midland, enable Calls, close CBTalk, request RECORD_AUDIO and (API 31+) BLUETOOTH_CONNECT. Instantiate controllers on main thread. onLink selects MidlandAudioRoute; onUnlink closes it; onLoss disarms and releases host TX. Host must verify actual AudioRecord/AudioTrack routes, station authorization, server grant, PTT ownership, microphone permission and foreground state. Test down/up without TX, explicitly arm only when ready, disarm on route/focus loss and disconnect on pause. A server-side timeout is essential. Legacy SCO API 26–30 and modern communication API 31+ are experimental; test on authorized dummy-load station. No physical validation.

RFCOMM SPP 00001101-0000-1000-8000-00805F9B34FB. Registration FF 01 00 01 00 0A 40 01 0B; notification vendor 000A, command 4003, payload 0B 40 event. Normal 72/73, reversed 70/71. Static research, not live captures.

For closed-source distribution, request a separate licence; GPLv3 does not grant a proprietary linking exception.
