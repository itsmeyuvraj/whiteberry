# WhiteBerry 🫐

A native **Apple Silicon (arm64)** macOS messaging app built in classic **BlackBerry OS / BB10** style with an **immutable hardware-derived BBM PIN identity** that stays the same even after reinstalling the app.

## Architecture

- **Native macOS Client (`macos/`)**: Swift 5.10 / SwiftUI + AppKit (`macOS 14+`, `arm64`), zero third-party dependencies.
  - **Immutable Hardware PIN (`Core/HardwareIdentity.swift`)**: Reads `IOPlatformSerialNumber` (with `IOPlatformUUID` fallback) via `IOKit` `IOPlatformExpertDevice`, computes `HKDF-SHA256` with domain separator `WHITEBERRY-PIN-v1`, and formats the iconic 8-char uppercase hex PIN (e.g., `7DEABFC4`). **Raw serial/UUID never leave the device.**
  - **Cryptographic Identity & E2EE (`Core/CryptoEngine.swift`)**: Persistent Ed25519 signing + X25519 key-agreement keys in macOS Keychain, optional Secure Enclave P-256 hardware binding, AES-256-GCM encrypted message envelopes and attachment blobs, and human-comparable Safety Numbers.
  - **Dual Transport (`Networking/`)**:
    - **LAN P2P (`LANTransport.swift`)**: Apple `Network.framework` Bonjour (`_whiteberry._tcp`) discovery with length-prefixed TCP framing for instant serverless messaging on the same Wi-Fi.
    - **WebSocket Relay (`RelayClient.swift`)**: Connects to the included self-hosted Go relay for internet delivery, presence, offline store-and-forward queues, groups, channels, and encrypted blob uploads.
- **Self-Hosted Relay Server (`relay-server/`)**: Zero-dependency **Go 1.24** server with custom RFC 6455 WebSocket codec, strict TOFU Ed25519 challenge-response authentication (`KEY_MISMATCH` rejects PIN spoofing), offline queue persistence, `PING!!!` rate limiting, group fanout, channel broadcasts, and `/api/blobs` encrypted media storage.
- **Shared Protocol & Test Vectors (`protocol/`)**: Complete wire specification (`SPECIFICATION.md`) and cross-language HKDF-SHA256 vectors (`test-vectors.json`).

## Full Classic BBM Feature Set

- **Immutable Hardware PIN & Barcode QR**: 8-char uppercase hex PIN, copy pill, CoreImage QR generator & image-file scanner.
- **D / R Receipt Badges**: Sending clock → Sent check → Electric blue **D** (Delivered) → Emerald green **R** (Read).
- **Live Typing Status**: `"is writing a message..."`.
- **PING!!!**: Red `PING!!!` alert with macOS window shake animation, Dock bounce, Force Touch haptic, and synthesized double-buzz tone (plus rate-limit cooldown).
- **Timed (Disappearing) Messages**: `1s` / `5s` / `15s` / `30s` / `60s` shielded blur until clicked to reveal, live countdown, and self-destruct.
- **Retract & Edit Messages**, Reply-to quotes, Reactions, Emoticons, Global & In-Chat Search, Pin/Mute Chats.
- **Voice Notes**: `AVAudioRecorder` AAC `.m4a` recording with live timer, waveform playback bubble, and `1x / 1.5x / 2x` speed toggle.
- **Drag-and-Drop Encrypted Files, HD Photos & Contact PIN Cards**.
- **Broadcast Messages**: One-way message to multiple selected contacts.
- **Profile, Availability & Now Playing**: Available / Busy / Away / Offline, custom display picture, status message, and Apple Music / Spotify listener (`DistributedNotificationCenter`).
- **Recent Updates (BBM Feeds)**: Timeline of friends' statuses, music updates, and contact additions with likes.
- **BBM Groups**: Shared **Chat**, **Pictures** gallery, **Lists** (checklists), and **Calendar** (events with RSVP).
- **BBM Channels**: Deterministic `C00XXXXX` Channel PINs, subscribe/unsubscribe, owner posts, likes, and threaded comments.
- **Privacy & Security**: X25519 + AES-256-GCM + Ed25519 E2EE, Safety Number verification modal, Block/Mute controls, JSON backup export, and native `MenuBarExtra`.

## Quick Start

### 1. Live Google Cloud Run Relay (Pre-Configured)

WhiteBerry's relay server is deployed on **Google Cloud Run** (`asia-southeast1`) backed by **Firestore Enterprise** (`whiteberry-db`) for persistent TOFU PIN bindings, offline queues, channels, and small encrypted blobs:

- **WebSocket URL (default in macOS app)**: `wss://whiteberry-relay.cloud.run/ws`
- **Health endpoint**: `https://whiteberry-relay.cloud.run/health`
- **Default `.run.app` URL (always active)**: `https://whiteberry-relay-ioeoaguvfq-as.a.run.app`

To run your own local relay instead (or switch back in **Settings → Relay URL**):

```bash
./scripts/run-relay.sh
```

Or deploy your own copy with Docker:

```bash
docker build -t whiteberry-relay ./relay-server
docker run -p 8443:8443 -v bbm-data:/data whiteberry-relay
```

Run the full integration test suite (with race detector):

```bash
cd relay-server && go test -race -v ./...
```

### 2. Build the Native macOS Apple Silicon App (requires macOS 14+ & Xcode 15+)

```bash
chmod +x scripts/build-macos.sh
./scripts/build-macos.sh
```

With [XcodeGen](https://github.com/yonaskolb/XcodeGen) installed, this generates `macos/WhiteBerry.xcodeproj` configured for `arm64` with `Info.plist` Bonjour/microphone/camera declarations and hardened entitlements. Without XcodeGen, it builds directly via `swift build -c release --arch arm64`.

### 3. Verify Cross-Language Protocol & Swift Structural Checks (Linux or macOS)

```bash
python3 scripts/verify-swift.py
```

## Security & Reinstall Model

| Event | Hardware PIN | Ed25519 Keychain Key | Behavior |
|-------|--------------|----------------------|----------|
| App reinstall / update | **Identical** | Preserved (Keychain) | Seamless login with exact same PIN & contacts |
| Full macOS erase & reinstall | **Identical** | Wiped | PIN remains identical; relay blocks silent swap with `KEY_MISMATCH` unless explicit rotation is enabled |
| Someone guesses your serial | Same PIN computed | Attacker lacks Ed25519 key | **Rejected** by challenge-response auth on both Relay & LAN |

> Note: On first launch, a removable showcase dataset (Maya Lin, Rohan Mehta, Elena Park, `Apple Silicon Builders` group, and `WhiteBerry Official` channel) is loaded so every BBM tab is immediately interactive. Clear it anytime via **Settings → Clear Demo / Local Data** — your hardware PIN stays unchanged.
