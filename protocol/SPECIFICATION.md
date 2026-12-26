# BBM Silicon — Wire Protocol & Immutable Hardware PIN Specification (v1)

## 1. Immutable Hardware PIN Identity

On Apple Silicon Macs (`arm64`), BBM Silicon derives a permanent, reinstall-proof 8-character uppercase hexadecimal **BBM PIN** (e.g., `7A3F9C2E`) from hardware identifiers exposed by `IOKit`'s `IOPlatformExpertDevice` service:

1. **Primary Hardware Identifier**: `IOPlatformSerialNumber` (logic board serial, trimmed and uppercased). Survives both app reinstalls and full macOS erase/reinstalls on real Apple Silicon hardware.
2. **Fallback Hardware Identifier**: `IOPlatformUUID` (used only when `IOPlatformSerialNumber` is absent or empty, e.g., in restricted VMs).
3. **Privacy Rule**: The raw `IOPlatformSerialNumber` and `IOPlatformUUID` **MUST NEVER** leave the device or be sent to any relay server, peer, or log file.
4. **Key Derivation Function (HKDF-SHA256)**:
   - `IKM` = UTF-8 bytes of `canonicalHardwareID` (trimmed, uppercased)
   - `Salt` = UTF-8 bytes of `"BBM-SILICON-SALT-2026-V1"`
   - `Info` = UTF-8 bytes of `"BBM-SILICON-PIN-v1"`
   - `PRK` = `HMAC-SHA256(key: Salt, message: IKM)`
   - `OKM` = `HMAC-SHA256(key: PRK, message: Info || 0x01)` (32 bytes)
   - **PIN**: First 4 bytes of `OKM`, formatted as 8 uppercase hex characters (`%02X%02X%02X%02X`).
   - **Extended Fingerprint**: Full first 16 bytes of `OKM` (32 uppercase hex chars) shown in the Hardware Identity Inspector.
   - **Channel PIN**: `C00` + first 5 uppercase hex characters of `SHA-256("BBM-CHANNEL-v1:" || creatorPIN || ":" || channelName || ":" || uuid)`.

> Note on Spoofing & Reinstalls: Knowing someone's hardware serial allows recomputing their 8-char PIN, **not** impersonating them. Every client generates an **Ed25519 signing keypair** and an **X25519 key-agreement keypair** stored in the macOS Keychain (with optional Secure Enclave P-256 hardware-binding attestation). The relay server enforces **Trust-On-First-Use (TOFU)** binding `PIN -> Ed25519 Public Key` and requires a live Ed25519 challenge-response signature on every WebSocket session. On app reinstall with Keychain preserved, keys and PIN stay identical. After a full OS wipe, the PIN remains identical and users explicitly re-verify or present a signed recovery token to rotate keys.

## 2. End-to-End Encryption (E2EE)

All 1-on-1 message payloads, voice note keys, and file attachment keys are encrypted end-to-end:

1. Sender derives shared secret: `S = X25519(senderPrivKey, recipientPubKey)`.
2. Derive message key with `HKDF-SHA256`:
   - `Salt` = random 16-byte nonce salt (hex in envelope)
   - `Info` = `"BBM-SILICON-E2EE-v1|" || senderPIN || "|" || recipientPIN || "|" || messageID`
   - `K` = 32-byte symmetric key
3. Encrypt JSON plaintext payload with **AES-256-GCM** (`12-byte nonce || ciphertext || 16-byte tag`).
4. Sign canonical transcript `"BBM-SIG-v1|" || messageID || "|" || senderPIN || "|" || recipientPIN || "|" || timestampMs || "|" || ciphertextBase64` with sender's **Ed25519** private key.
5. Relay server routes the opaque envelope without possessing `S` or `K`.

Attachment blobs (images, voice notes, documents) are encrypted locally with a fresh random 32-byte AES-256-GCM key before upload; the blob URL/ID, symmetric key, nonce, SHA-256 digest, filename, and MIME type travel inside the E2EE message envelope.

## 3. Dual Transport Architecture

Clients run both transports simultaneously via `TransportManager`:

- **LAN Transport (Bonjour / `Network.framework`)**: Advertises `_bbmsilicon._tcp` with TXT records `pin`, `name`, `ver=1`. Frames are length-prefixed (`4-byte big-endian uint32` + UTF-8 JSON frame) over TCP with mutual Ed25519 challenge-response handshake. Preferred when a peer is reachable locally (sub-5ms delivery, zero internet required).
- **Relay Transport (WebSocket)**: Connects to `ws://` or `wss://` `/ws`. Supports internet delivery, presence broadcasts, **offline store-and-forward queue** (up to 500 messages / 30 days per PIN), group fanout, channel broadcasts, and encrypted blob relay (`POST /api/blobs`, `GET /api/blobs/{id}`).
- **Deduplication**: Every frame carries a UUID `id`; clients deduplicate across LAN and Relay seamlessly.

## 4. Wire Frame Envelope

Every message on both WebSocket and LAN TCP is a UTF-8 JSON `WireFrame`:

```json
{
  "version": 1,
  "id": "uuid-string",
  "type": "auth_challenge | auth_response | auth_ok | auth_error | ping_pong | message | receipt | typing | presence | contact_invite | contact_response | retract | edit | profile_update | group_sync | channel_post | channel_comment | channel_subscribe | feed_event | lookup_pin | lookup_result | error",
  "from": "7A3F9C2E",
  "to": "B14D08F3",
  "timestamp": 1766776139000,
  "payload": { }
}
```

### Delivery Status Lifecycle (Classic BBM Ticks)

| State | UI Badge | Meaning |
|-------|----------|---------|
| `sending` | Clock icon | Queued locally in offline outbox |
| `sent` | Grey `✓` / `S` | Accepted by Relay Server (stored for delivery) |
| `delivered` | Electric Blue `D` | Delivered to recipient device (via LAN or Relay) |
| `read` | Emerald Green `R` | Opened/viewed by recipient (or reveal started for timed message) |
| `failed` | Red `!` | Permanent delivery failure (tap to retry) |
| `retracted` | Strikethrough muted | Recalled by sender |

### Authentication Handshake (Relay & LAN)

1. Server sends `auth_challenge`: `{ "nonce": "<base64-32-bytes>", "server_time": <ms> }`.
2. Client signs `"BBM-AUTH-v1|" + pin + "|" + nonce + "|" + timestamp` using its Ed25519 private key and sends `auth_response` with `pin`, `display_name`, `status_message`, `availability`, `now_playing`, `signing_pub_key`, `agreement_pub_key`, `nonce`, `signature`, `timestamp`, `key_rotation`.
3. Server validates:
   - `pin` matches `^[0-9A-F]{8}$`.
   - Ed25519 signature is valid over the exact nonce & timestamp.
   - If `pin` was previously registered with a different `signing_pub_key`, rejects with `KEY_MISMATCH` unless explicit key-rotation policy is allowed (prevents silent PIN hijacking!).
4. Server responds with `auth_ok`, drains any offline queued envelopes for `pin`, sends current presence snapshots of subscribed contacts, and begins live routing.
