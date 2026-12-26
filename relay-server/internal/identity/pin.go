package identity

import (
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"regexp"
	"strings"
)

const (
	// PINSalt and PINInfo must match HardwareIdentity.swift and protocol/test-vectors.json exactly.
	PINSalt = "BBM-SILICON-SALT-2026-V1"
	PINInfo = "BBM-SILICON-PIN-v1"
)

var (
	pinRegex        = regexp.MustCompile(`^[0-9A-F]{8}$`)
	channelPINRegex = regexp.MustCompile(`^C00[0-9A-F]{5}$`)
)

// DerivePIN computes the immutable 8-character uppercase hex BBM PIN and 32-char extended fingerprint
// from an Apple Silicon hardware identifier using HKDF-SHA256 (extract + single expand block).
func DerivePIN(rawHardwareID string) (pin string, fingerprint string, err error) {
	canonical := strings.ToUpper(strings.TrimSpace(rawHardwareID))
	if canonical == "" {
		return "", "", fmt.Errorf("hardware identifier cannot be empty")
	}

	extract := hmac.New(sha256.New, []byte(PINSalt))
	extract.Write([]byte(canonical))
	prk := extract.Sum(nil)

	expand := hmac.New(sha256.New, prk)
	expand.Write([]byte(PINInfo))
	expand.Write([]byte{0x01})
	okm := expand.Sum(nil)

	return strings.ToUpper(hex.EncodeToString(okm[:4])),
		strings.ToUpper(hex.EncodeToString(okm[:16])),
		nil
}

// DeriveChannelPIN derives a deterministic BBM Channel PIN formatted as C00XXXXX.
func DeriveChannelPIN(creatorPIN, channelName, uniqueID string) string {
	sum := sha256.Sum256([]byte("BBM-CHANNEL-v1:" + strings.ToUpper(creatorPIN) + ":" + channelName + ":" + uniqueID))
	return "C00" + strings.ToUpper(hex.EncodeToString(sum[:]))[:5]
}

// IsValidPIN checks whether a string is a valid 8-character uppercase hex BBM PIN.
func IsValidPIN(pin string) bool {
	return pinRegex.MatchString(pin)
}

// IsValidChannelPIN checks whether a string is a valid BBM Channel PIN (C00XXXXX).
func IsValidChannelPIN(pin string) bool {
	return channelPINRegex.MatchString(pin)
}

// VerifyAuthSignature verifies the client's Ed25519 signature over the session challenge transcript.
func VerifyAuthSignature(pin, nonce string, timestamp int64, pubKeyB64, sigB64 string) (bool, error) {
	pubBytes, err := base64.StdEncoding.DecodeString(pubKeyB64)
	if err != nil {
		return false, fmt.Errorf("invalid signing public key encoding: %w", err)
	}
	if len(pubBytes) != ed25519.PublicKeySize {
		return false, fmt.Errorf("invalid ed25519 public key length: %d", len(pubBytes))
	}
	sigBytes, err := base64.StdEncoding.DecodeString(sigB64)
	if err != nil {
		return false, fmt.Errorf("invalid signature encoding: %w", err)
	}
	if len(sigBytes) != ed25519.SignatureSize {
		return false, fmt.Errorf("invalid ed25519 signature length: %d", len(sigBytes))
	}
	transcript := fmt.Sprintf("BBM-AUTH-v1|%s|%s|%d", pin, nonce, timestamp)
	return ed25519.Verify(ed25519.PublicKey(pubBytes), []byte(transcript), sigBytes), nil
}
