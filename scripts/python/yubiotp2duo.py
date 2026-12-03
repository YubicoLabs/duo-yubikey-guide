#!/usr/bin/env python3
"""Convert a ykman --config-output file (Yubico format) to Duo YubiKey AES import lines.

Writes a new DUO_IMPORT_FILE (overwrites it) with one line per key:
serial,private_id,aes_key   (no header row, as Duo's import box expects)
The serial is built from the YubiKey serial number with SERIAL_FORMAT, for example YK31234567-OTP.
A line without a YubiKey serial number gets its public ID as the serial instead.
"""
import csv, re, sys

# --- Edit these (or pass the file names as arguments: yubiotp2duo.py <source> <destination>) ---
SOURCE_FILE = "yubiotp.csv"         # the ykman --config-output file
DUO_IMPORT_FILE = "duo-import.csv"  # the file to create for the Duo import
SERIAL_FORMAT = "YK{serial}-OTP"    # Duo token serial; {serial} = the YubiKey serial number
# -----------------------------------------------------------------------------------------------

MODHEX = re.compile(r"^[cbdefghijklnrtuv]{2,32}$")
HEX12, HEX32 = re.compile(r"^[0-9a-f]{12}$"), re.compile(r"^[0-9a-f]{32}$")
YK_SERIAL = re.compile(r"^[1-9][0-9]*$")

src = sys.argv[1] if len(sys.argv) > 1 else SOURCE_FILE
dst = sys.argv[2] if len(sys.argv) > 2 else DUO_IMPORT_FILE
rows, seen, bad = [], {}, 0
with open(src, newline="") as f:
    for n, r in enumerate(csv.reader(f), 1):
        if not r or not "".join(r).strip():
            continue                      # skip blank lines
        yk, pub, priv, key = (x.strip().lower() for x in r[0:4]) if len(r) >= 4 else ("", "", "", "")
        if not (MODHEX.match(pub) and HEX12.match(priv) and HEX32.match(key)):
            bad += 1
            print(f"line {n}: skipped, not a valid Yubico OTP record", file=sys.stderr)
            continue
        if YK_SERIAL.match(yk):
            serial = SERIAL_FORMAT.format(serial=yk)
        else:
            serial = pub
            print(f"line {n}: no YubiKey serial number, using the public ID {pub} as the serial", file=sys.stderr)
        if serial in seen:                # same key programmed again: keep the newer credential
            print(f"line {n}: replaces line {seen[serial][0]} for {serial}", file=sys.stderr)
            rows[seen[serial][1]] = (serial, priv, key)
            seen[serial] = (n, seen[serial][1])
        else:
            seen[serial] = (n, len(rows))
            rows.append((serial, priv, key))
with open(dst, "w", newline="") as f:
    csv.writer(f, lineterminator="\n").writerows(rows)
print(f"{len(rows)} token(s) written to {dst}; {bad} line(s) skipped")
sys.exit(1 if bad else 0)
