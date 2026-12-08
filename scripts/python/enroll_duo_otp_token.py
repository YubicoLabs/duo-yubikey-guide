#!/usr/bin/env python3
"""Program YubiKeys for Duo OTP (Yubico OTP or OATH-HOTP), import the tokens into Duo and attach them to users.
Single key: set USERNAME and leave BULK_CSV empty. Bulk: set BULK_CSV to a CSV file with a 'username' column.
The YubiKey can be connected over USB or placed on an NFC reader (set READER).
Requires: ykman 5.x on the PATH, and pip install duo_client
"""
import base64, csv, datetime, getpass, os, re, secrets, struct, subprocess, sys
import duo_client

# --- Edit these ---
IKEY = "DIXXXXXXXXXXXXXXXXXX"              # Admin API integration key
SKEY = ""                                  # Admin API secret key; leave empty to be prompted (recommended)
API_HOST = "api-xxxxxxxx.duosecurity.com"  # Admin API hostname
METHOD = "yubico-otp"                      # yubico-otp = Yubico OTP in an OTP slot (Duo type yk)
                                           # hotp-slot  = OATH-HOTP touch-to-type (OTP slot)
                                           # hotp-oath  = OATH-HOTP in Yubico Authenticator (OATH application)
SLOT = 2                                   # yubico-otp and hotp-slot: 1 = short touch, 2 = long touch
DIGITS = 6                                 # HOTP code length: 6 or 8 (Duo token type h6 or h8)
ISSUER = "Duo"                             # hotp-oath: issuer label shown in Yubico Authenticator
REQUIRE_TOUCH = True                       # hotp-oath: require a touch to generate each code
OATH_PASSWORD = ""                         # hotp-oath: OATH password, at least 8 characters; needed for FIPS approved mode on FIPS keys
                                           # "" = ask only when a key needs one (it has a password, or it's a FIPS 140-3 key)
OTP_SERIAL_FORMAT = "YK{serial}-OTP"       # Duo serial for Yubico OTP tokens; {serial} = the YubiKey serial number
HOTP_SERIAL_FORMAT = "YK{serial}-HOTP"     # Duo serial for HOTP tokens; {serial} = the YubiKey serial number
OVERWRITE = False                          # False = stop if the slot or OATH account is already programmed
READER = ""                                # NFC: part of the NFC reader's name (ykman list --readers); "" = USB
USERNAME = "jsmith"                        # single-key mode: Duo username to enroll
BULK_CSV = ""                              # bulk mode: CSV file with a 'username' column; "" = single-key mode
RESULTS_CSV = "duo-enrollment-results.csv" # log of what was done (no secrets); appended on every run
# ------------------

MODHEX = "cbdefghijklnrtuv"


def ykman(*args):
    """Run ykman and return its output; raise without echoing the arguments (they can contain secrets)."""
    p = subprocess.run(["ykman", *args], capture_output=True, text=True)
    if p.returncode != 0:
        name = " ".join(args[2:4] if args[:1] in (("--device",), ("--reader",)) else args[:2])
        raise RuntimeError(f"ykman {name} failed: {(p.stderr or p.stdout).strip()}")
    return p.stdout


_oath_password = OATH_PASSWORD


def oath_password(dev):
    """Return the OATH password for this key, or None if it has none and needs none.
    A key without a password gets one when OATH_PASSWORD is set, or when it's a FIPS key that isn't in
    FIPS approved mode yet (FIPS 140-3 keys refuse new OATH accounts until a password is set)."""
    global _oath_password
    status = ykman(*dev, "oath", "info")
    has_password = re.search(r"Password protection:\s*enabled", status) is not None
    needs_password = re.search(r"FIPS approved:\s*False", status) is not None
    if not (has_password or needs_password or OATH_PASSWORD):
        return None
    if not _oath_password:
        _oath_password = getpass.getpass("  OATH password (used for every key in this run): ")
        if not has_password and getpass.getpass("  Confirm the OATH password: ") != _oath_password:
            _oath_password = ""
            raise RuntimeError("The OATH passwords don't match.")
    if not has_password:
        if len(_oath_password) < 8:
            _oath_password = ""
            raise RuntimeError("The OATH password must be at least 8 characters.")
        ykman(*dev, "oath", "access", "change", "--new-password", _oath_password)
    return _oath_password


def connected_key():
    """Return (serial, ykman device arguments) for the YubiKey to program."""
    if READER:
        # NFC: ykman list doesn't show keys on an NFC reader, so read the serial with ykman info
        dev = ("--reader", READER)
        m = re.search(r"Serial number:\s*(\d+)", ykman(*dev, "info"))
        if not m:
            raise RuntimeError(f"No YubiKey with a readable serial number on reader '{READER}'.")
        return m.group(1), dev
    serials = ykman("list", "--serials").split()
    if len(serials) != 1:
        raise RuntimeError(f"Connect exactly one YubiKey ({len(serials)} found).")
    return serials[0], ("--device", serials[0])


def enroll(admin, username):
    users = admin.get_users_by_name(username)
    if not users:
        raise RuntimeError(f"No Duo user named '{username}'.")
    user = users[0]

    yk, dev = connected_key()
    if METHOD in ("yubico-otp", "hotp-slot") and not OVERWRITE:
        if f"Slot {SLOT}: programmed" in ykman(*dev, "otp", "info"):
            raise RuntimeError(f"Slot {SLOT} on YubiKey {yk} is already programmed (set OVERWRITE = True to replace it).")

    if METHOD == "yubico-otp":
        public_id = "".join(MODHEX[b >> 4] + MODHEX[b & 15] for b in b"\xff\x00" + struct.pack(">I", int(yk)))
        private_id, aes_key = secrets.token_hex(6), secrets.token_hex(16)
        ykman(*dev, "otp", "yubiotp", str(SLOT), "--public-id", public_id,
              "--private-id", private_id, "--key", aes_key, "--force")
        duo_type, token_serial = "yk", OTP_SERIAL_FORMAT.format(serial=yk)
        token = admin.add_yubikey_token(serial=token_serial, private_id=private_id, aes_key=aes_key)
    else:
        secret = secrets.token_bytes(20)
        b32 = base64.b32encode(secret).decode()
        if METHOD == "hotp-oath":
            pw = oath_password(dev)
            pw_args = ("--password", pw) if pw else ()
            accounts = [a.strip() for a in ykman(*dev, "oath", "accounts", "list", *pw_args).splitlines()]
            if f"{ISSUER}:{username}" in accounts and not OVERWRITE:
                raise RuntimeError(f"OATH account {ISSUER}:{username} already exists on YubiKey {yk}.")
            ykman(*dev, "oath", "accounts", "add", "--oath-type", "HOTP", "--digits", str(DIGITS),
                  "--algorithm", "SHA1", "--counter", "0", "--issuer", ISSUER, "--force", *pw_args,
                  *(["--touch"] if REQUIRE_TOUCH else []), username, b32)
        elif METHOD == "hotp-slot":
            ykman(*dev, "otp", "hotp", str(SLOT), b32, "--digits", str(DIGITS), "--force")
        else:
            raise RuntimeError("METHOD must be yubico-otp, hotp-slot or hotp-oath.")
        duo_type, token_serial = f"h{DIGITS}", HOTP_SERIAL_FORMAT.format(serial=yk)
        add = admin.add_hotp6_token if DIGITS == 6 else admin.add_hotp8_token
        token = add(serial=token_serial, secret=secret.hex(), counter=0)

    admin.add_user_token(user["user_id"], token["token_id"])
    return {"yubikey_serial": yk, "duo_type": duo_type, "token_serial": token_serial, "token_id": token["token_id"]}


def log(row):
    new = not os.path.exists(RESULTS_CSV)
    with open(RESULTS_CSV, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["timestamp", "username", "method", "yubikey_serial", "duo_type",
                                          "token_serial", "token_id", "status", "message"])
        if new:
            w.writeheader()
        w.writerow({"timestamp": datetime.datetime.now().isoformat(timespec="seconds"), "method": METHOD, **row})


if METHOD not in ("yubico-otp", "hotp-slot", "hotp-oath") or DIGITS not in (6, 8) or SLOT not in (1, 2):
    sys.exit("Check METHOD (yubico-otp, hotp-slot, hotp-oath), DIGITS (6 or 8) and SLOT (1 or 2).")
if BULK_CSV:
    with open(BULK_CSV, newline="") as f:
        usernames = [r["username"].strip() for r in csv.DictReader(f) if r.get("username", "").strip()]
else:
    usernames = [USERNAME]

admin = duo_client.Admin(ikey=IKEY, skey=SKEY or getpass.getpass("Admin API secret key: "), host=API_HOST)

for i, username in enumerate(usernames, 1):
    connect = "Place the YubiKey for" if READER else "Connect ONLY the YubiKey for"
    answer = input(f"[{i}/{len(usernames)}] {connect} '{username}', "
                   "then press Enter (s = skip, q = quit): ").strip().lower()
    if answer == "q":
        break
    if answer == "s":
        log({"username": username, "status": "skipped", "message": ""})
        continue
    try:
        result = enroll(admin, username)
        log({"username": username, "status": "enrolled", "message": "", **result})
        print(f"  Enrolled: {username} <- YubiKey {result['yubikey_serial']}, "
              f"Duo token {result['duo_type']} {result['token_serial']}")
    except (RuntimeError, OSError) as e:
        log({"username": username, "status": "failed", "message": str(e)})
        print(f"  FAILED: {username}: {e}", file=sys.stderr)
    if len(usernames) > 1:
        input(f"  Remove the YubiKey for '{username}', then press Enter.")
