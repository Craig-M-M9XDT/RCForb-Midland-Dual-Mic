# RCForb-compatible iOS client — M9XDT preview

Native SwiftUI iOS 16+ app. The current Xcode target is not the old Kotlin Compose scaffold.

## Screen map

| Android | iOS preview |
| --- | --- |
| Login | RemoteHams account sign-in |
| Lobby | Searchable station lobby, All online / My stations, saved station IDs, refresh, account settings |
| Station selection | Dedicated radio dashboard immediately visible; explicit trusted-host Connect |
| LCD / VFO A and B | Always visible readouts, server-driven values, signal meters, tuning steps, drag knobs, direct Hz entry |
| Mode / filter | Server-advertised mode and filter menus |
| Controls | Advertised button grid; receive-only allowlist is interactive |
| Adjustments | Advertised ranges and receive-only slider allowlist; local volume |
| Status | Live advertised meters, messages, status and transport counters |
| Chat / request tune | Chat sheet, bounded history, explicit tune request |
| PTT | Fixed bottom PTT, explicit TX arming, emergency release, verified HFP and Midland input setup |
| Settings | Account and station preferences; station details, RX diagnostics, Midland / HFP and TX configuration |

No fake frequency is shown while awaiting server data. Disabled controls indicate missing state or access. The station still needs an explicit trusted-host connection because legacy station traffic is not encrypted. Automatic RX activation is attempted on connection; it may require audio configuration.

Not complete Android parity: private/VPN endpoint entry, selectable skins, unrestricted dynamic controls, rotator, amplifier, antenna switch panels, independent non-HFP microphone TX and desktop functionality remain outstanding. The native app is not yet validated against a real radio or iPhone. TX is experimental: only use an authorized dummy-load station with verified audio and server-side timeout.

## Build

On macOS open `iosApp/iosApp.xcodeproj`. GitHub Actions tests both Swift packages, compiles the simulator and physical ARM64 iPhone/iPad app, and packages an unsigned IPA for sideloading. A valid Apple signature/provisioning profile is required to install. See repository Releases for confirmed builds.

Original RCForb client by Ramon E. Tristani. M9XDT integration and native iOS development by Craig M (M9XDT). See repository attribution and independent Midland library licensing.
