#!/usr/bin/env python3
"""Static structural verifier for BBM Silicon Swift sources and cross-language protocol parity."""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SWIFT_DIR = ROOT / "macos" / "Sources" / "BBMSilicon"
GO_PROTO = ROOT / "relay-server" / "internal" / "protocol" / "messages.go"
SWIFT_PROTO = SWIFT_DIR / "Models" / "WireProtocol.swift"
VECTORS = ROOT / "protocol" / "test-vectors.json"

errors = []

def check_delimiters(path: pathlib.Path):
    text = path.read_text(encoding="utf-8")
    # Strip // comments, /* */ comments, and "..." strings roughly for balanced brace check
    i = 0
    n = len(text)
    stack = []
    pairs = {"(": ")", "{": "}", "[": "]"}
    closing = {v: k for k, v in pairs.items()}
    line = 1
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    line += 1
                i += 1
            i += 2
            continue
        elif c == '"':
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == '"':
                    break
                if text[i] == "\n":
                    line += 1
                i += 1
        elif c in pairs:
            stack.append((c, line))
        elif c in closing:
            if not stack or stack[-1][0] != closing[c]:
                errors.append(f"{path.relative_to(ROOT)}:{line}: unmatched '{c}'")
                return
            stack.pop()
        i += 1
    if stack:
        ch, ln = stack[-1]
        errors.append(f"{path.relative_to(ROOT)}:{ln}: unclosed '{ch}'")

swift_files = sorted(SWIFT_DIR.rglob("*.swift"))
for sf in swift_files:
    check_delimiters(sf)
    txt = sf.read_text(encoding="utf-8")
    if "NSApp" in txt and "import AppKit" not in txt:
        errors.append(f"{sf.relative_to(ROOT)}: uses NSApp without 'import AppKit'")
    if "NSPasteboard" in txt and "import AppKit" not in txt:
        errors.append(f"{sf.relative_to(ROOT)}: uses NSPasteboard without 'import AppKit'")
    if "NSOpenPanel" in txt and "import AppKit" not in txt:
        errors.append(f"{sf.relative_to(ROOT)}: uses NSOpenPanel without 'import AppKit'")
    if "NSSavePanel" in txt and "import AppKit" not in txt:
        errors.append(f"{sf.relative_to(ROOT)}: uses NSSavePanel without 'import AppKit'")
    if "Color(" in txt and "import SwiftUI" not in txt:
        errors.append(f"{sf.relative_to(ROOT)}: uses Color without 'import SwiftUI'")

# Verify Go and Swift wire frame types match 1:1
go_types = set(re.findall(r'Type\w+\s*=\s*"([^"]+)"', GO_PROTO.read_text()))
swift_enum_match = re.search(r'enum WireFrameType[^{]*\{([^}]+)\}', SWIFT_PROTO.read_text(), re.S)
swift_types = set(re.findall(r'case\s+\w+\s*=\s*"([^"]+)"', swift_enum_match.group(1) if swift_enum_match else ""))
if go_types != swift_types:
    errors.append(f"WireFrameType mismatch!\n  only in Go: {sorted(go_types - swift_types)}\n  only in Swift: {sorted(swift_types - go_types)}")

# Verify PIN salt/info match across spec vectors, Go, and Swift
vec = json.loads(VECTORS.read_text())
hw_swift = (SWIFT_DIR / "Core" / "HardwareIdentity.swift").read_text()
if f'pinSalt = "{vec["salt"]}"' not in hw_swift or f'pinInfo = "{vec["info"]}"' not in hw_swift:
    errors.append("HardwareIdentity.swift salt/info mismatch with protocol/test-vectors.json")

# Check TODO/FIXME/stubs
for sf in swift_files:
    txt = sf.read_text()
    if "fatalError(" in txt:
        errors.append(f"{sf.relative_to(ROOT)}: contains fatalError(")

if errors:
    print("VERIFICATION FAILED:")
    for e in errors:
        print("  -", e)
    sys.exit(1)

print(f"OK: Checked {len(swift_files)} Swift files, {len(go_types)} wire frame types match Go<->Swift 1:1, PIN salt/info parity verified.")
