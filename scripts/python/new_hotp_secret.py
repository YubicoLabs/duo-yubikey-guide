#!/usr/bin/env python3
"""Generate a random 20-byte OATH-HOTP secret and print it in hex (for the Duo import)
and Base32 (for the YubiKey)."""
import base64, secrets

secret = secrets.token_bytes(20)
print("HEX (Duo):       ", secret.hex())
print("BASE32 (YubiKey):", base64.b32encode(secret).decode())
