#!/usr/bin/env python3
"""List a Duo user's OTP hardware tokens (YubiKey AES / HOTP) and detach or delete one or all of them
through the Duo Admin API. Requires: pip install duo_client
"""
import getpass, sys
import duo_client

# --- Edit these ---
IKEY = "DIXXXXXXXXXXXXXXXXXX"            # Admin API integration key
SKEY = ""                                # Admin API secret key; leave empty to be prompted (recommended)
API_HOST = "api-xxxxxxxx.duosecurity.com"  # Admin API hostname
USERNAME = "jsmith"                      # Duo username (or username alias)
TOKEN_TYPE = "yk"                        # yk = YubiKey AES (Yubico OTP), h6 = HOTP 6-digit, h8 = HOTP 8-digit
TOKEN_SERIAL = ""                        # serial to act on; "" = list only; "ALL" = every token of TOKEN_TYPE
ACTION = "detach"                        # detach = remove from this user only; delete = delete from Duo (all users)
DRY_RUN = True                           # True = show what would happen; False = make the change
# ------------------

if ACTION not in ("detach", "delete"):
    sys.exit("ACTION must be 'detach' or 'delete'.")

skey = SKEY or getpass.getpass("Admin API secret key: ")
admin = duo_client.Admin(ikey=IKEY, skey=skey, host=API_HOST)

users = admin.get_users_by_name(USERNAME)
if not users:
    sys.exit(f"No Duo user named '{USERNAME}'.")
user = users[0]

tokens = admin.get_user_tokens(user["user_id"])
print(f"Hardware tokens for {USERNAME} ({user['user_id']}):")
for t in tokens:
    print(f"  type={t['type']:<3} serial={t['serial']:<20} token_id={t['token_id']}")
if not TOKEN_SERIAL:
    sys.exit(0)

targets = [t for t in tokens if t["type"] == TOKEN_TYPE and
           (TOKEN_SERIAL == "ALL" or t["serial"].lower() == TOKEN_SERIAL.lower())]
if not targets:
    sys.exit(f"No {TOKEN_TYPE} token matching '{TOKEN_SERIAL}' is attached to {USERNAME}.")

for t in targets:
    what = (f"detach {t['type']} token {t['serial']} from {USERNAME}" if ACTION == "detach"
            else f"delete {t['type']} token {t['serial']} from Duo (removes it from every user)")
    if DRY_RUN:
        print(f"DRY RUN: would {what}")
        continue
    try:
        if ACTION == "detach":
            admin.delete_user_token(user["user_id"], t["token_id"])
        else:
            admin.delete_token(t["token_id"])
        print(f"Done: {what}")
    except RuntimeError as e:
        print(f"Failed to {what}: {e}", file=sys.stderr)
