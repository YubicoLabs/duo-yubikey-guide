#!/usr/bin/env python3
"""Convert a Base32 OATH secret (as used by ykman and Yubico Authenticator) to the hex form
the Duo hardware token import expects."""
import base64, sys

# --- Edit these (or pass the secret as an argument: base32_to_hex.py <secret>) ---
BASE32_SECRET = "PASTE_BASE32_SECRET_HERE"   # for example, the secret ykman --generate printed
# ----------------------------------------------------------------------------------

s = (sys.argv[1] if len(sys.argv) > 1 else BASE32_SECRET).upper().replace(" ", "")
print(base64.b32decode(s + "=" * (-len(s) % 8)).hex())
