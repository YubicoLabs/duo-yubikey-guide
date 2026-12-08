# Cisco Duo + YubiKey: Configuration and Lifecycle Guide

## 1. Scope and prerequisites

Duo handles each YubiKey interface as a separate authenticator. FIDO2 becomes a **Roaming authenticator (passkey / WebAuthn)**. Yubico OTP becomes a **YubiKey AES** hardware token. OATH-HOTP becomes an **HOTP 6-digit or 8-digit** hardware token. One YubiKey 5 can carry all three, but Duo enrolls, enforces and removes each one separately ([Duo: Use YubiKeys with Duo](https://duo.com/docs/yubikey)).

| YubiKey function | Where it lives on the key | Duo object (API type) | Who enrolls it | Phishing-resistant |
| --- | --- | --- | --- | --- |
| FIDO2 / WebAuthn | FIDO2 application | Passkey (roaming authenticator) | User self-enrolls; admin can pre-enroll keys | Yes |
| Yubico OTP | OTP slot 1 or 2 | Hardware token, YubiKey AES (`yk`) | Admin: import + attach | No |
| OATH-HOTP touch-to-type | OTP slot 1 or 2 | Hardware token, HOTP 6/8-digit (`h6`/`h8`) | Admin: import + attach | No |
| OATH-HOTP in Yubico Authenticator | OATH application | Hardware token, HOTP 6/8-digit (`h6`/`h8`) | Admin: import + attach | No |

### 1.1. How the three OTP options differ

The two HOTP options run the same algorithm and use the same Duo token type. What differs is where the secret is stored on the key and how the code reaches the login field.

|  | Yubico OTP | OATH-HOTP touch-to-type | OATH-HOTP in Yubico Authenticator |
| --- | --- | --- | --- |
| Algorithm | Yubico's format: 44-character modhex string, AES-128 encrypted | Standard OATH HOTP (RFC 4226), 6 or 8 digits | Standard OATH HOTP (RFC 4226), 6 or 8 digits |
| How the code gets in | Touch the key; it types the OTP and presses Enter | Touch the key; it types the digits and presses Enter | User clicks Calculate on the account in the app (USB or NFC) and types the code |
| Credentials per key | One per slot | One per slot | Up to 64 on YubiKey 5 firmware 5.7 and later; 32 on earlier firmware. TOTP and HOTP accounts share this limit |
| Counter drift | None; never needs a resync | Every touch advances the counter, even accidental ones | Each code generated advances the counter |

Yubico OTP and touch-to-type HOTP share the same two OTP slots, so one key can hold one of each. The OATH application is separate from those slots. None of the three resists phishing.

The YubiKey's OATH application holds up to 64 credentials on firmware 5.7.0 and later, and 32 on older firmware ([Yubico: OATH application](https://docs.yubico.com/hardware/yubikey/yk-tech-manual/yk5-apps-oath.html)). TOTP and HOTP accounts count against the same limit. The two OTP slots are a separate store and don't count toward it. To check a key, `ykman info` shows its firmware version and `ykman oath accounts list` shows the accounts already stored.

### 1.2. Edition and trial notes

- **Trial:** a new Duo account gets a 30-day Duo Advantage trial. You can switch it to a Premier trial from the Billing page. When it ends, the account drops to Duo Free automatically (up to 10 users) ([Getting Started](https://duo.com/docs/getting-started)).
- **Enforcement needs a paid tier.** The Authentication Methods policy needs Essentials, Advantage or Premier. Duo Free can control only the New User policy ([Policy & Control](https://duo.com/docs/policy)).
- **Self-service portal** (users adding or removing their own keys) needs Essentials or higher ([Self-Service Portal](https://duo.com/docs/self-service-portal)).
- **Admin API** comes with paid Essentials, Advantage and Premier plans, and with Advantage or Premier trials ([Admin API](https://duo.com/docs/adminapi)).
- **Before day 30:** Duo warns that a downgrade can revert policy settings. Write them down or export them with the Admin API first.

### 1.3. What you need

- **Admin roles:** Owner or Administrator to create or edit policies. Owner, Administrator, User Manager, Security Analyst or Help Desk to import and attach tokens. Owner to create an Admin API application or assign tokens and passkeys to other admins.
- **A protected application with the Universal Prompt turned on.** The traditional iframe prompt reached end of support on March 30, 2024 ([Universal Prompt Update Guide](https://duo.com/docs/universal-prompt)). For a trial lab, Duo Single Sign-On with Duo Directory as the identity store works, and both come with the trial.
- **YubiKey model:** Yubico OTP and HOTP need a key with OTP and OATH support. Duo says to use the YubiKey 5 or 5 FIPS series if one key will do both FIDO2 and passcodes. Security Key series keys are FIDO-only. YubiKey 5 FIPS keys with firmware 5.7 are validated under FIPS 140-3: their OATH application needs a password before it accepts accounts (4.3.1), and their OTP slots (Yubico OTP and touch-to-type HOTP) aren't among the validated functions. Keys with firmware 5.4.3 are validated under FIPS 140-2 Level 2: FIPS approved mode needs an OATH password and an access code on both OTP slots, but the key doesn't enforce either (3.1, 4.3.1).
- **Yubico Authenticator for Desktop:** version 7.5.0 or later, Duo's documented way to program OTP slots. The steps in this guide follow its menus. The current release is 7.5.1 on Windows and 7.5.0 on macOS and Linux ([download Yubico Authenticator](https://www.yubico.com/products/yubico-authenticator/#h-download-yubico-authenticator)).
- **YubiKey Manager CLI (`ykman`):** version 5.9.x, 5.9.0 or later, for scripting ([ykman releases](https://developers.yubico.com/yubikey-manager/Releases/)). Version 5.9.0 added the `--generate` option used in 4.3.2. The current 5.x release is 5.9.2; on Windows, install `yubikey-manager-5.9.2-win64.msi`. Don't install the 6.0.0 beta listed at the top of that page: its commands differ (see 1.6).
- **Python 3 or PowerShell:** for converting secrets between hex and Base32, and for running the scripts.
- **Menu labels:** Duo's current admin docs say **Devices → Hardware Tokens**. The YubiKey page still says **2FA Devices → Hardware Tokens**, the older label for the same page.

**Treat every OTP secret as a credential.** Duo warns that compromised token seeds could lead to 2FA bypass. Generate seeds on a trusted admin workstation, import them, then destroy the working files.

**How the scripts in this guide are set up:** any value you might need to change (username, slot number, file name, secret, digit count) is a variable at the top of the block, between `--- Edit these ---` markers. Update those variables before you run the block. Command blocks come in a PowerShell version for Windows and a bash version for Linux and macOS.

### 1.4. Files in this repository

Every script in this guide is also saved as a file in this repository, so you can run it without copying it from the page. The repository is organized like this:

```text
Duo/
├── README.md            This guide
├── .gitignore           Keeps files that can hold secrets out of git
├── .gitattributes       Line-ending rules per file type
├── examples/            Sample input files for the scripts
│   └── users-example.csv
└── scripts/
    ├── powershell/      Windows scripts (Windows PowerShell 5.1 or PowerShell 7)
    └── python/          Python 3 versions of the same scripts (Windows, Linux, macOS)
```

**How the folders are organized:**

- **Repository root:** the guide and the git settings.
  - `.gitignore` excludes every CSV file except the ones in `examples/`, plus PSKC files and Python cache folders. The scripts' working files (ykman `--config-output` files, Duo import files and enrollment results) can contain OTP secrets or user data, so they never end up in the repository.
  - `.gitattributes` checks out PowerShell scripts with Windows line endings (CRLF) and everything else with Unix line endings (LF), so the files behave the same on every computer.
- **`scripts/powershell/`:** one script per task, named in PowerShell's Verb-Noun style (for example `Add-DuoOtpToken.ps1`). They need no extra modules; the scripts that program YubiKeys need ykman on the PATH.
- **`scripts/python/`:** the same tasks as the PowerShell scripts, named in Python's snake\_case style (for example `enroll_duo_otp_token.py`). `requirements.txt` lists the one dependency, Duo's `duo_client` library, which the Admin API scripts use.
- **`examples/`:** sample input you can copy and edit. `users-example.csv` shows the format the bulk enrollment scripts expect: a `username` header, then one Duo username per line.

Each script starts with an `--- Edit these ---` block for the values you might need to change. Copy the script, or run it from the repository after editing those values. The table below lists every file and the section of this guide that explains it.

| Path | Purpose | Section |
| --- | --- | --- |
| `README.md` | This guide | — |
| `scripts/powershell/Add-DuoOtpToken.ps1` | Program YubiKeys, import tokens into Duo and attach them to users (single key or bulk) | 4.6 |
| `scripts/powershell/Remove-DuoOtpToken.ps1` | List, detach or delete a user's OTP/HOTP tokens through the Admin API | 6.3 |
| `scripts/powershell/yubiotp2duo.ps1` | Convert a ykman `--config-output` file into Duo YubiKey AES import lines | 3.3 |
| `scripts/powershell/New-HotpSecret.ps1` | Generate an HOTP secret in hex and Base32 | 4.2.1, 4.3.2 |
| `scripts/powershell/ConvertFrom-Base32Secret.ps1` | Convert a Base32 secret to hex for Duo | 4.3.2 |
| `scripts/powershell/Add-HotpOathAccount.ps1` | Generate an HOTP secret, add it to the YubiKey's OATH application and print the Duo import line | 4.3.2 |
| `scripts/python/enroll_duo_otp_token.py` | Python version of `Add-DuoOtpToken.ps1` | 4.6 |
| `scripts/python/remove_duo_otp_token.py` | Python version of `Remove-DuoOtpToken.ps1` | 6.3 |
| `scripts/python/yubiotp2duo.py` | Python version of `yubiotp2duo.ps1` | 3.3 |
| `scripts/python/new_hotp_secret.py` | Python version of `New-HotpSecret.ps1` | 4.2.1, 4.3.2 |
| `scripts/python/base32_to_hex.py` | Python version of `ConvertFrom-Base32Secret.ps1` | 4.3.2 |
| `scripts/python/requirements.txt` | Python dependency (`duo_client`) for the Admin API scripts | 6.3, 4.6 |
| `examples/users-example.csv` | Sample input for bulk enrollment | 4.6 |

**Files the scripts create.** When you run the scripts, they write their output (`yubiotp.csv`, `duo-import.csv`, `duo-enrollment-results.csv` and so on) to the folder you run them from. Run them from a working folder outside the repository, such as `C:\YubiKey-Provisioning`, and delete those files when you finish. If you do run them inside the repository, `.gitignore` keeps the files out of git, but they still sit on disk until you delete them. Install the Python dependency with `pip install -r scripts/python/requirements.txt` (on Windows: `py -m pip install -r scripts\python\requirements.txt`).

### 1.5. Where to run the commands

- **Windows:** use a PowerShell window (Windows PowerShell 5.1 or PowerShell 7). A normal window works for `ykman otp` and `ykman oath` commands. `ykman fido` commands only work in a PowerShell window opened with **Run as administrator**.
- **Linux or macOS:** use a terminal. The bash blocks also run in zsh, the default shell on macOS.
- **Working folder:** create a folder for provisioning files, for example `C:\YubiKey-Provisioning` or `~/yubikey-provisioning`, and change to it with `cd` before you run anything. Commands that create files, such as `yubiotp.csv` and `duo-import.csv`, write them there. Don't work from `C:\Program Files\Yubico\YubiKey Manager CLI`, because standard users can't write files there.
- **ykman on the PATH:** on Windows, `ykman.exe` is in `C:\Program Files\Yubico\YubiKey Manager CLI`. If PowerShell says `ykman` isn't recognized, add that folder to the PATH, or replace `ykman` in the commands with `& 'C:\Program Files\Yubico\YubiKey Manager CLI\ykman.exe'`.
- **Python:** the command is `python3` on Linux and macOS, and usually `py` or `python` on Windows.
- **One YubiKey at a time:** connect only the key you're configuring. If several keys are connected, add `--device <serial>` right after `ykman`.

### 1.6. USB or NFC

The ykman commands and scripts in this guide work with a YubiKey on USB or on an NFC reader. A command without a device option uses the one YubiKey connected over USB. To use a key on an NFC reader with ykman 5.9, put `--reader "<reader name>"` right after `ykman`, for example `ykman --reader "ACR122" otp info`. `ykman list --readers` shows the reader names, and part of a name is enough if it matches only one reader. Keep the key on the reader until the command or script finishes.

- `ykman list` and `ykman list --serials` show only USB keys. For a key on a reader, `ykman --reader "<reader name>" info` shows its serial number.
- `--reader` can't be combined with `--device`.
- The enrollment scripts (4.6) and the HOTP one-step script (4.3.2) have a reader variable (`$Reader` or `READER`). Leave it empty for USB. The converters and the Admin API scripts don't talk to the YubiKey, so they work the same either way.
- On Windows, `ykman fido` commands need an Administrator PowerShell window over NFC too.
- A YubiKey 5 FIPS key with firmware 5.7 (FIPS 140-3) accepts an OATH password and new OATH accounts over NFC only through a secure channel (SCP03 or SCP11). ykman uses SCP11b automatically when the key has an SCP11b key; otherwise it reports "Unable to manage OATH over NFC without SCP". Program these keys over USB.
- Signing in works differently from programming. Codes from an OTP slot are typed only over USB; desktop NFC readers don't type them. Over NFC, a phone reads the code from the slot set up for NDEF (`ykman otp ndef <slot>`). Yubico Authenticator on a phone reads OATH codes (4.3) over NFC.
- ykman 6, currently in beta, drops `--reader` and finds NFC keys automatically; you select them with `--device SERIAL`. This guide uses ykman 5.9.

## 2. FIDO2 / WebAuthn security keys

FIDO2 needs no secret import. You allow roaming authenticators in policy, and users register their YubiKey in the Universal Prompt. It's the only one of the three YubiKey methods that resists phishing, and the only one that works for Duo Passwordless. It also doesn't use the OTP slots ([Duo: Use YubiKeys with Duo](https://duo.com/docs/yubikey)).

### 2.1. The FIDO2 PIN

A new YubiKey has no FIDO2 PIN, and you don't need to set one before the user's first sign-in. When the user registers the key as a passkey (2.4), Duo asks them to create a PIN. You only set a PIN yourself when you enroll a key for a user (2.5). To set or change a PIN, open **Passkeys** in Yubico Authenticator, or run `ykman fido access change-pin`. On Windows, run ykman fido commands in a PowerShell window opened as Administrator. Duo Passwordless only works with keys that support a PIN or biometric, such as the YubiKey 5, Security Key and Bio series.

**Users can manage the PIN themselves.** On Windows, they go to **Settings → Accounts → Sign-in options → Security Key → Manage**, where they can change the PIN or reset the key. On macOS and Linux, they open `chrome://settings/securityKeys` in Chrome. Neither needs extra software. If Yubico Authenticator is installed, users can also change the PIN or reset the key under **Passkeys**, on any platform. On Windows, it may ask for administrator rights before it opens **Passkeys**. A reset deletes every passkey on the key, including the Duo registration. The user then registers the key again (2.4), and you remove the old passkey from their Duo account (6.1).

### 2.2. Allow roaming authenticators in policy

1. Go to **Policies**, open **Global Policy** (or your custom policy) and click **Authentication methods**.
2. Under the 2FA options, enable **Roaming authenticator (passkey / WebAuthn)**. It's on by default for USB, Bluetooth and NFC keys and for phone passkeys.
3. Optional: enable **Require user verification with a PIN or biometric**. It's off by default. It blocks keys that can't do FIDO2 user verification. Keys registered before you turned it on may need to be removed and registered again (Duo KB article 8091).
4. For passwordless sign-in to Duo SSO applications, enable **Roaming authenticator** under the passwordless SSO options too. Accounts created in June 2025 or later have the passwordless methods on by default.
5. Click **Save**. Policy changes take effect immediately ([Policy & Control](https://duo.com/docs/policy)).

### 2.3. Turn on self-service for the application

Self-service lets users add, rename and remove their own authentication methods from the Duo Universal Prompt, through **Other options → Manage devices**. A user who isn't enrolled yet doesn't need it: the New User policy sends them straight into enrollment, where they can register the YubiKey (2.4). Self-service is what lets an already enrolled user register a YubiKey later, for example someone who enrolled with Duo Push, or who needs a second or replacement key. If it's off for an application, that application's Universal Prompt doesn't offer **Manage devices**. Users can still add a key in Duo Central when its own self-service options are on (below), or an admin enrolls it for them (2.5). You turn it on for each application separately, and it needs Essentials or higher.

1. Go to **Applications → Applications** and open the application.
2. Under **Settings**, next to **Self-service portal**, check **Let users remove devices, add new devices, and reactivate Duo Mobile**, then click **Save**.
3. Review **Policies → Self-Service Portal**. The default self-service policy allows only Verified Duo Push, platform authenticators and roaming authenticators. It blocks users who aren't enrolled.

The self-service policy controls who can open the portal. Which devices a user can add there depends on the policy of the application they came from. Users in Bypass status can't open the portal ([Self-Service Portal](https://duo.com/docs/self-service-portal)).

**Duo Central has its own self-service options.** They're in **Applications → Duo Central → Configuration & Policy → Self-service portal**, and both main options are on by default. Click **Save settings** after a change.

- **Enable the self-service portal for Duo Central and allow access to the portal in the login prompt** adds **Manage devices** under **Other options** when users sign in to Duo Central. It's also the main switch: when you clear it, the standalone URL option disappears, and users can't manage their devices from Duo Central at all.
- **Enable a standalone URL for the self-service portal that will appear on Duo Central and can be shared** adds the **Devices** link at the top of Duo Central (2.4). While a user has no applications in the launcher, the empty launcher also shows a **Manage devices** button; it goes away once an application appears. The option also makes the shareable address shown under it (it ends in `/devices`) open device management. When it's off, that address only opens the launcher.
- **Allow unenrolled users to enroll 2FA devices into Duo when the New User Policy is set to "Allow Access without 2FA"** only matters for users who aren't in Duo yet, under that New User Policy.

### 2.4. User registers the key

**First-time enrollment** (the user has no Duo device yet, and the New User policy that applies to the application, set in the Global Policy unless a custom policy overrides it, is **Require enrollment**, the default):

1. The user signs in to a protected application and lands in Duo enrollment.
2. They choose **Security key** and click **Continue**.
3. They follow the browser prompts and touch the key.
4. When asked, they create a PIN (a new YubiKey has none) or enter the key's existing PIN.
5. When Duo confirms, they click **Continue**.

**Adding a key later:** users have two ways to do this.

- **From an application's Universal Prompt** (self-service must be on for that application, 2.3): click **Other options** → **Manage devices**, authenticate with an existing method (or a bypass code), then click **Add a device** → **Security key**.
- **From Duo Central**, the application launcher on your Duo SSO site: click **Devices** at the top of the page. A user with no applications in the launcher also sees a **Manage devices** button, which does the same. Then click **Add a device** → **Security key** → **Continue**, and follow the browser prompts. **Devices** and **Manage devices** appear only when Duo Central's standalone URL option is on (2.3). If more than 30 seconds pass between signing in and clicking them, Duo asks the user to sign in again.

Things to know:

- The browser may also offer a QR code for registering a phone. A phone registered this way counts as a roaming authenticator, which matters if you want to allow only YubiKeys (see section 5).
- U2F-only keys such as the YubiKey NEO-n don't work in the Universal Prompt.
- To sign in, users touch the key when prompted. On Safari for macOS and any browser on iOS, they click **Use security key** first. Apps with embedded browsers need Duo Desktop to hand the passkey step off to the system browser ([Universal Prompt guide](https://guide.duo.com/universal-prompt)).

### 2.5. Admin enrolls a key for a user (optional)

1. Insert the user's key into your computer. Use Chrome, Edge, Firefox or Safari.
2. Go to **Users → Users**, open the user, and in the **Passkeys** table click **Add security key**.
3. Touch the key and complete the browser prompts.
4. Hand the key to the user.

Limits: you can enroll more than one key for the same user, and a user can have up to 100. Keys can't be moved between users. You must be signed in directly to that Duo customer account ([Manage Authentication Devices](https://duo.com/docs/administration-devices)).

**2FA or passwordless.** A key that already has a PIN when you enroll it, with the PIN entered at the browser prompt, works for 2FA and for passwordless sign-in to Duo SSO applications such as Duo Central. The user signs in with the key and its PIN, without a password. Duo's documentation describes admin-enrolled keys as 2FA only, so check the key's registration details after you enroll it: "(2fa only)" there means it can't be used for passwordless sign-in (2.7).

**Admin-enrolled keys with a PIN.** With **Require user verification with a PIN or biometric** on in the user's effective policy, Duo asks for the key's PIN at every login. A key with no PIN can't authenticate until a PIN is set on it or it's re-enrolled ([Duo KB 8091](https://help.duo.com/s/article/8091)). To hand over a key that's ready to use:

1. **Set a temporary PIN** before you enroll the key. On Windows, use **Settings → Accounts → Sign-in options → Security Key → Manage**. On macOS or Linux, open `chrome://settings/securityKeys` in Chrome. On any platform, you can also use Yubico Authenticator (Passkeys → set PIN) or the command below. On Windows, run the command in a PowerShell window opened as Administrator.
2. **Optional: force a PIN change.** On keys that support it, `ykman fido access force-change` makes the key demand a new PIN before its next use, so the user replaces your temporary PIN. If the key doesn't support it, ykman says "Force change PIN is not supported on this YubiKey."
3. **Enroll the key** with the 2.5 steps above. If the browser asks for a PIN during registration, enter the temporary PIN.
4. **Hand over the key**, and send the temporary PIN through a different channel. The user can change it in Windows Settings, in Chrome on macOS or Linux (2.1), in Yubico Authenticator, or with `ykman fido access change-pin`. Changing the PIN doesn't affect the Duo registration; only a reset of the key deletes its FIDO2 credentials.
5. **Turn on Require user verification** in the user's effective Authentication methods policy (2.2).

**PowerShell (Windows, run as Administrator) or bash (Linux or macOS):** the same commands work in either shell. Each command prompts for the PINs.

```bash
ykman fido access change-pin      # set the temporary PIN (prompts for the new PIN)
ykman fido access force-change    # optional: require a new PIN before next use (prompts for the current PIN)
```

Alternatively, enroll the key without a PIN and have the user set one before their first login, in Windows Settings, in Chrome on macOS or Linux (2.1), or in Yubico Authenticator. A key enrolled without a PIN may register as 2FA only. For passwordless sign-in, enroll it with a PIN (above), or have the user register it themselves (2.4).

### 2.6. YubiKeys for Duo admin logins

Each admin adds their own key. In the Admin Panel, click your name in the upper-right corner, choose **Edit Profile**, scroll to **Passkeys**, and click **Add Passkey** → **Continue**. Insert the key and follow the browser prompts. If the registration requires user verification and the key has no FIDO2 PIN yet, the browser asks you to create one before you touch the key (on Windows, in the **Windows Security** dialog). The key then appears under **Passkeys** as **Security key**, **Security key 02** and so on; click the pencil icon to rename it, or the trash can icon to remove it. A key shared between an end-user account and an admin account must be registered separately for each ([Manage Administrators](https://duo.com/docs/administration-admins)).

**Admin passkeys with user verification (PIN).** Duo's admin documentation lists "WebAuthn FIDO2 security keys with biometric or PIN verification" as admin passkeys. **Admin Login Settings** has no separate user-verification switch, so what you control is that the key has a PIN before it's registered (2.1).

**Optional: make passkeys the only admin method.** Go to **Users → Administrators → Admin Login Settings**. Under **Admin Authentication Methods**, use **Only allow administrators to authenticate with** to keep only **Passkeys**, or add **Yubikey AES** as a backup. Duo won't let you turn off the method you used for the current login. Make sure every admin has an allowed method before you save.

### 2.7. Verify registrations

- **Devices → Passkeys** lists every security key and passkey with its user. You can export to CSV, JSON or PDF. "(2fa only)" in a key's registration details means it can't be used for passwordless sign-in.
- API: `GET /admin/v1/users/[user_id]/webauthncredentials` lists a user's credentials. `GET /admin/v1/webauthncredentials/[webauthnkey]` returns full details, including `aaguid`, `registered_as`, `transports`, `uv_capable` and `passwordless_authorized` ([Admin API](https://duo.com/docs/adminapi)).
- In the Authentication Log, the factor shows as `WebAuthn Security Key` (Duo plans to replace this with `Roaming authenticator (2fa)`) or as `Roaming authenticator (passwordless)`.

## 3. Yubico OTP (YubiKey AES token)

Program a new Yubico OTP credential into a slot, import its Private ID and AES key into Duo as a **YubiKey AES** token named after the YubiKey's serial number, then attach the token to the user. Duo has to hold the AES secret to validate the OTP. The factory YubiCloud credential can't be read back, so you always generate new values ([Duo: Use YubiKeys with Duo](https://duo.com/docs/yubikey)).

To program, import and attach keys in one step, either one key or many in bulk, use the scripts in 4.6.

### 3.1. Choose the slot

- **Slot 1** fires on a short touch (0.3–1.5 s). Yubico programs it at the factory for the YubiCloud OTP service.
- **Slot 2** fires on a long touch (2–5 s). It ships blank.
- If you overwrite the factory credential in slot 1, it can't be recovered. Any service that used it stops working until you upload a new credential to YubiCloud.
- **Recommendation:** program the Duo credential in slot 2, then swap the slots (3.4). The Duo credential ends up on the short touch, which is easier for users, and the factory credential moves to the long touch instead of being overwritten.
- **FIPS 140-2 Level 2 keys (firmware 5.4.3):** FIPS approved mode requires an access code on both OTP slots, including the one Duo doesn't use. It's required but not enforced: the key accepts slot configurations without one. Set the codes with `ykman otp settings <slot> --new-access-code <12 hex characters>` after you program and swap the slots, because a swap needs the codes removed first (3.4). On 5.7 keys the OTP slots aren't FIPS 140-3 validated, so there's nothing to set.
- Check what's already programmed: `ykman otp info`.

### 3.2. Program the slot with Yubico Authenticator (Duo's documented method)

1. Insert the YubiKey and open Yubico Authenticator for Desktop. Confirm it shows the model, firmware version and serial number. Note the serial number: the Duo token is named after it (3.5).
2. Open the left-side menu and click **Slots** (the finger-tapping icon at the bottom left).
3. Click the slot you chose, then click **Yubico OTP** under **Setup**.
4. Click the **Use serial** (sparkles) icon next to **Public ID** to fill it in from the YubiKey's serial number.
5. Click the **Generate random** (arrows) icons next to **Private ID** and **Secret key**.
6. **Keep the three values before you save.** You can't read them back off the key afterward. Copy them somewhere secure, or have Yubico Authenticator write them to a CSV file with the export menu under the fields:
   - **Create new export file:** after you click **Save**, Yubico Authenticator asks where to save the file (the default name is `yubico-otp-<public ID>.csv`). The menu then shows that file, and the next keys you program are added to it.
   - **Select file:** adds the key to an existing CSV file, for example one that already holds earlier keys from the same batch.
   - **No export file:** writes nothing, so copy the values by hand.

   Each key becomes one line in the same Yubico format that `ykman --config-output` writes: `serial,public_id,private_id,aes_key,access_code,timestamp,`. The `yubiotp2duo` converters in 3.3 turn the file into Duo import lines. The app writes the line only if it can read the key's serial number. The note under the menu about uploading exported credentials refers to YubiCloud, which Duo doesn't need. The file holds the secrets, so delete it after the import (7.5). Cancelling before you save discards the new values.
7. Click **Save**.

### 3.3. Program with ykman, for scripting or bulk runs (alternative to 3.2)

Edit the variables, then run the block for your system from your working folder.

**PowerShell (Windows)**, from your working folder:

```powershell
# --- Edit these ---
$Slot       = 2                 # OTP slot to program: 1 = short touch, 2 = long touch
$OutputFile = '.\yubiotp.csv'   # created on the first run, appended on later runs
# ------------------
ykman otp yubiotp $Slot --serial-public-id --generate-private-id --generate-key --config-output $OutputFile
```

**bash (Linux or macOS)**, from your working folder:

```bash
# --- Edit these ---
SLOT=2                    # OTP slot to program: 1 = short touch, 2 = long touch
OUTPUT_FILE=yubiotp.csv   # created on the first run, appended on later runs
# ------------------
ykman otp yubiotp "$SLOT" --serial-public-id --generate-private-id --generate-key --config-output "$OUTPUT_FILE"
```

- The command prints the public ID, private ID and secret key, then asks you to confirm. Add `--force` to skip the prompt in a script.
- `--serial-public-id` builds a 12-character modhex public ID from the serial. It starts with `vvcccc`.
- `--config-output` opens the file in append mode. The first run creates the file, and each later run adds one line per key, so one file can collect a whole batch. Each line is in Yubico format: `serial,public_id,private_id,aes_key,access_code,timestamp,`.
- Duo needs a serial, the private ID and the AES key on each line, with no header row. The converters below build the serial from the YubiKey serial number in field 1, as `YK<serial>-OTP` (for example `YK31234567-OTP`), and use the public ID from field 2 for any line without a serial number. They write a new file, replacing it if it already exists:

**Python (validates every record).** Save as `yubiotp2duo.py`, set `SOURCE_FILE` and `DUO_IMPORT_FILE` at the top, then, from a terminal opened in your working folder, run `python3 yubiotp2duo.py` (on Windows, use py or python instead of python3). Passing the two file names as arguments overrides the variables:

```python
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
```

The script checks that each public ID is modhex, each private ID is 12 hex characters and each AES key is 32 hex characters. It reports and skips any line that fails, and exits with code 1 if it skipped anything. If the same YubiKey appears on two lines, for example because it was programmed twice, the newer line wins and the script says so. It doesn't carry over the access code or timestamp.

**PowerShell equivalent (validates every record).** Save as `yubiotp2duo.ps1`, set the two defaults in the `param` block, then, from a PowerShell window opened in your working folder, run `.\yubiotp2duo.ps1`. Passing `-Path` and `-Destination` overrides the defaults:

```powershell
<#
.SYNOPSIS
  Convert a ykman --config-output file (Yubico format) to Duo YubiKey AES import lines.
.DESCRIPTION
  Writes a new Destination file (overwrites it) with one line per key:
  serial,private_id,aes_key   (no header row, as Duo's import box expects)
  The serial is built from the YubiKey serial number with SerialFormat, for example YK31234567-OTP.
  A line without a YubiKey serial number gets its public ID as the serial instead.
  Works in Windows PowerShell 5.1 and PowerShell 7.
.EXAMPLE
  .\yubiotp2duo.ps1
.EXAMPLE
  .\yubiotp2duo.ps1 -Path .\yubiotp-batch-01.csv -Destination .\duo-import-batch-01.csv
#>
param(
    # --- Edit these defaults (or pass -Path / -Destination / -SerialFormat when you run the script) ---
    [string]$Path = '.\yubiotp.csv',             # the ykman --config-output file
    [string]$Destination = '.\duo-import.csv',   # the file to create for the Duo import
    [string]$SerialFormat = 'YK{0}-OTP'          # Duo token serial; {0} = the YubiKey serial number
    # ---------------------------------------------------------------------------------------------------
)

$rows = New-Object System.Collections.Generic.List[string]
$seen = @{}
$bad = 0
$n = 0
foreach ($line in Get-Content -LiteralPath $Path) {
    $n++
    if (-not ($line -replace '[,\s]', '')) { continue }   # skip blank lines
    $f = $line.Split(',')
    if ($f.Count -ge 4) {
        $yk = $f[0].Trim(); $pub = $f[1].Trim().ToLower(); $priv = $f[2].Trim().ToLower(); $key = $f[3].Trim().ToLower()
    } else {
        $yk = ''; $pub = ''; $priv = ''; $key = ''
    }
    if (-not ($pub -cmatch '^[cbdefghijklnrtuv]{2,32}$' -and
              $priv -cmatch '^[0-9a-f]{12}$' -and
              $key -cmatch '^[0-9a-f]{32}$')) {
        $bad++
        Write-Warning "line ${n}: skipped, not a valid Yubico OTP record"
        continue
    }
    if ($yk -match '^[1-9][0-9]*$') {
        $serial = $SerialFormat -f $yk
    } else {
        $serial = $pub
        Write-Warning "line ${n}: no YubiKey serial number, using the public ID $pub as the serial"
    }
    if ($seen.ContainsKey($serial)) {   # same key programmed again: keep the newer credential
        Write-Warning "line ${n}: replaces line $($seen[$serial].Line) for $serial"
        $rows[$seen[$serial].Index] = "$serial,$priv,$key"
        $seen[$serial].Line = $n
    } else {
        $seen[$serial] = @{ Line = $n; Index = $rows.Count }
        $rows.Add("$serial,$priv,$key")
    }
}

if ($rows.Count -gt 0) {
    Set-Content -LiteralPath $Destination -Value $rows -Encoding ascii
} else {
    Set-Content -LiteralPath $Destination -Value '' -NoNewline -Encoding ascii
}
Write-Output "$($rows.Count) token(s) written to $Destination; $bad line(s) skipped"
if ($bad -gt 0) { exit 1 }
```

It runs the same checks as the Python script and exits with code 1 if it skipped anything. If execution policy blocks a downloaded copy, run `Unblock-File .\yubiotp2duo.ps1` first.

**PowerShell one-liner (no validation), from a PowerShell window opened in your working folder:**

```powershell
# --- Edit these ---
$SourceFile    = '.\yubiotp.csv'      # the ykman --config-output file
$DuoImportFile = '.\duo-import.csv'   # the file to create for the Duo import
$SerialFormat  = 'YK{0}-OTP'          # Duo token serial; {0} = the YubiKey serial number
# ------------------
Get-Content -LiteralPath $SourceFile | Where-Object { $_.Trim() } | ForEach-Object { $f = $_ -split ','; @(($SerialFormat -f $f[0].Trim()), $f[2].Trim(), $f[3].Trim()) -join ',' } | Set-Content -LiteralPath $DuoImportFile -Encoding ascii
```

`-Encoding ascii` stops Windows PowerShell 5.1 from adding a byte-order mark. That matters if a script later reads the file and sends it to the Admin API. The one-liner takes the YubiKey serial number from field 1 without checking it. ykman always fills that field, but use a converter script for files from other tools.

**Recommended batch workflow:**

1. Use a new ykman output file for each batch, for example `--config-output yubiotp-batch-2026-12-01.csv`. The first key creates it and each later key appends to it.
2. When the batch is done, run the converter to produce `duo-import-batch-2026-12-01.csv`.
3. Open it, copy all lines into Duo's **CSV token data** box (3.5), and import. The Admin Panel import is a paste box, not a file upload.
4. Securely delete both files. A new file per batch means you never paste tokens that are already imported, and no file of AES keys keeps growing over time.

- `--upload` no longer works. In ykman 5.9.2 it's hidden and fails with "Automated YubiCloud upload support has been ended." Duo doesn't need YubiCloud anyway.
- **Optional hardening:** lock the slot configuration with an access code so nobody can reprogram it without the code: `ykman otp settings 2 --new-access-code <12 hex chars>`. Every later `ykman otp` command that changes this slot then needs `--access-code`.

### 3.4. Swap the OTP slots

Swapping exchanges the two slot configurations. A credential that fired on a long touch now fires on a short one, and the other way round. Duo doesn't need any change: the secrets stay the same, so the YubiKey AES or HOTP token keeps working. Only the touch length the user needs is different.

Swap the slots when:

- You programmed the Duo credential in slot 2, as recommended in 3.1. After the swap it fires on the short touch, and the factory credential stays on the key on the long touch.
- Users find the 2–5 second long touch awkward or keep triggering the wrong slot.

Swapping moves whatever is in both slots, including credentials for other services. Run `ykman otp info` first so you know what's there. It doesn't touch Yubico Authenticator (OATH) accounts or FIDO2 credentials.

**With Yubico Authenticator:**

1. Insert the YubiKey and open Yubico Authenticator. Click the menu icon at the upper left and select **Slots**.
2. Under **Manage**, select **Swap slots**. In a narrow window, **Manage** is behind the menu icon at the upper right.
3. Click **Swap**.
4. The configuration that was in the short-touch slot is now in the long-touch slot, and the other way round ([Yubico Authenticator: Swap slots](https://docs.yubico.com/software/yubikey/tools/authenticator/auth-guide/yubico-otp.html#swap-slots)).

**With ykman:**

**PowerShell (Windows) or bash (Linux or macOS):** the same commands work in either shell.

```bash
ykman otp info     # before: shows which slots are programmed
ykman otp swap     # asks "Swap the two slots of the YubiKey?"; add --force in scripts
ykman otp info     # after: confirm the configurations moved
```

**If you set an access code on a slot:** The swap command doesn't use the access code, so it can't swap a protected slot. Remove the code, swap, then set it again on the slot the configuration moved to. If both slots have access codes, remove both first.

**PowerShell (Windows):**

```powershell
# --- Edit these ---
$Slot       = 2                    # slot that holds the access code now
$AccessCode = 'REPLACE_12_HEX'     # that slot's current access code (12 hex characters)
# ------------------
$NewSlot = 3 - $Slot               # after the swap, the configuration is in the other slot
ykman otp --access-code $AccessCode settings $Slot --delete-access-code
ykman otp swap
ykman otp settings $NewSlot --new-access-code $AccessCode
```

**bash (Linux or macOS):**

```bash
# --- Edit these ---
SLOT=2                       # slot that holds the access code now
ACCESS_CODE=REPLACE_12_HEX   # that slot's current access code (12 hex characters)
# ------------------
NEW_SLOT=$((3 - SLOT))       # after the swap, the configuration is in the other slot
ykman otp --access-code "$ACCESS_CODE" settings "$SLOT" --delete-access-code
ykman otp swap
ykman otp settings "$NEW_SLOT" --new-access-code "$ACCESS_CODE"
```

**Afterward:** if the key is already in use, tell the user which touch length to use now and test a sign-in (3.7 or 4.2.5). For a new key, continue with 3.5 (or 4.2.3 for touch-to-type HOTP).

### 3.5. Import the token into Duo

1. In the Duo Admin Panel, go to **Devices → Hardware Tokens** and click **Import Hardware Tokens**.
2. Set the token type drop-down to **YubiKey AES**.
3. In **CSV token data**, enter `<serial>,<Private ID>,<Secret key>`, one token per line. The serial is `YK`, the YubiKey's serial number and `-OTP`, for example `YK31234567-OTP,0c87995578ee,a4d093a9bd09e124e917b6720356a13b`. The converters in 3.3 produce these lines.
4. Click **Import Hardware Tokens**. The token appears in the Hardware Tokens list under that serial.

The import page labels the YubiKey fields `<serial number>,<private identity>,<secret key>`. Duo's YubiKey documentation puts the Public ID in the serial field, but Duo doesn't use the serial to match a passcode to the token, so any unique label works. This guide uses the YubiKey's serial number because it identifies the physical key: `ykman info` and Yubico Authenticator both show it. If a key's serial number can't be read, use its Public ID instead; every code the key types starts with it.

Format checks from the Admin API spec: the private ID is 12 hex characters and the AES key is 32 hex characters ([Admin API](https://duo.com/docs/adminapi)). A serial number can be up to 128 characters. The API equivalent is `POST /admin/v1/tokens` with `type=yk`, `serial`, `private_id` and `aes_key`.

### 3.6. Attach the token to the user

1. Go to **Users → Users**, open the user, scroll to the **Hardware Tokens** table and click **Add Hardware Token**.
2. Pick the token by serial number (you can type to search), then click **Attach**.

You can also do this from the token's side: **Devices → Hardware Tokens** → click the serial → **Users** table → **Attach User**. Duo lets one token belong to several users, and one user can have up to 100 tokens. Keep it one token to one user so the logs show who actually signed in. API: `POST /admin/v1/users/[user_id]/tokens` with `token_id` ([Manage Authentication Devices](https://duo.com/docs/administration-devices)).

**For Duo admin logins** (Owner role only; Essentials and up): go to **Users → Administrators → Administrators**, open the admin, choose the token in the **Secondary authentication** drop-down, then click **Save Changes**.

### 3.7. Test it

1. Make sure **Hardware tokens** is allowed in the effective Authentication methods policy. It's on by default.
2. Sign in to a protected application. In the Universal Prompt, click **Other options** and choose the YubiKey passcode option.
3. Touch the key with the right touch length for the slot. The key types the OTP and presses Enter.
4. In the Authentication Log, the event's factor shows as `yubikey_passcode`.

YubiKey AES tokens never need resynchronizing. Duo's API docs say tokens in native AES mode don't need it.

## 4. OATH-HOTP (HOTP token)

OATH-HOTP gives the user a 6- or 8-digit code. You generate a secret, write it to the YubiKey, and import the same secret into Duo as an **HOTP 6-digit** or **HOTP 8-digit** hardware token. Duo's documented route for third-party OTP generators is an admin-imported hardware token; Duo's TOTP enrollment by QR code is for Duo Mobile. Use HOTP rather than TOTP. Duo doesn't fully support TOTP drift, and it can't resync imported TOTP tokens ([Manage Authentication Devices](https://duo.com/docs/administration-devices)).

The secret can live in one of two places on the key, which gives two ways to use it. Each has its own section below, from generating the secret to testing a sign-in:

- **OATH-HOTP touch-to-type (4.2):** the secret goes in an OTP slot, and the key types the code when the user touches it.
- **OATH-HOTP in Yubico Authenticator (4.3):** the secret is an account in the YubiKey's OATH application, and the user gets the code from Yubico Authenticator.

The one thing that trips people up: **Duo wants the secret in hex, and the YubiKey tools want it in Base32.** In ykman 5.9.2, both `ykman otp hotp` and `ykman oath accounts add` take the key in Base32.

To program, import and attach keys in one step, either one key or many in bulk, use the scripts in 4.6.

### 4.1. Choose the method

|  | OATH-HOTP touch-to-type | OATH-HOTP in Yubico Authenticator |
| --- | --- | --- |
| Where the secret lives | OTP slot 1 or 2 | OATH application |
| How the user gets a code | Touches the key; it types the code and presses Enter | Opens Yubico Authenticator (desktop over USB or mobile over NFC), clicks **Calculate** on the account, types the code |
| Credentials per key | One per slot (two slots, shared with Yubico OTP) | Up to 64 on firmware 5.7 and later; 32 on earlier firmware (TOTP and HOTP share this limit) |
| Touch requirement | Always | Optional |
| Counter drift risk | Every accidental touch moves the counter forward | Every generated code moves the counter forward |
| Program it with | Yubico Authenticator (**Slots**) or `ykman otp hotp` | Yubico Authenticator (**Add account**) or `ykman oath accounts add --oath-type HOTP` |
| FIPS 140-3 keys (firmware 5.7) | The OTP slots aren't among the FIPS 140-3 validated functions | Validated; set an OATH password first (4.3.1). Required and enforced |
| FIPS 140-2 Level 2 keys (firmware 5.4.3) | Validated; set an access code on both OTP slots (3.1). Required but not enforced | Validated; set an OATH password (4.3.1). Required but not enforced |

### 4.2. OATH-HOTP touch-to-type

The secret goes in OTP slot 1 or 2. When the user touches the key, it types the code and presses Enter. Use slot 2 if slot 1 still holds a Yubico OTP credential (3.1).

On a FIPS 140-2 Level 2 key (firmware 5.4.3), also set an access code on both OTP slots after programming (3.1). It's required for FIPS approved mode but not enforced.

#### 4.2.1. Generate the secret

Neither Duo nor Yubico Authenticator generates this secret. Duo expects you to supply the seed for an imported token, and Yubico Authenticator's slot OATH-HOTP form asks you to enter one ([Yubico Authenticator: Slots](https://docs.yubico.com/software/yubikey/tools/authenticator/auth-guide/yubico-otp.html)). `ykman otp hotp` can't generate one either. Generate a 20-byte (160-bit) secret with one of these commands. Each prints the same secret in both encodings: hex for Duo and Base32 for the YubiKey.

**bash (Linux or macOS):**

```bash
python3 -c "import secrets,base64;k=secrets.token_bytes(20);print('HEX (Duo):       ',k.hex());print('BASE32 (YubiKey):',base64.b32encode(k).decode())"
```

**PowerShell (Windows)**, Windows PowerShell 5.1 or PowerShell 7:

```powershell
$bytes = New-Object byte[] 20
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($bytes); $rng.Dispose()
$alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
$bits = -join ($bytes | ForEach-Object { [Convert]::ToString($_, 2).PadLeft(8, '0') })
$b32 = -join (0..([math]::Ceiling($bits.Length / 5) - 1) | ForEach-Object {
    $alphabet[[Convert]::ToInt32($bits.Substring($_ * 5, [math]::Min(5, $bits.Length - $_ * 5)).PadRight(5, '0'), 2)]
})
$hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
"HEX (Duo):        $hex"
"BASE32 (YubiKey): $b32"
```

`scripts/powershell/New-HotpSecret.ps1` and `scripts/python/new_hotp_secret.py` do the same. Keep both values for the next two steps.

#### 4.2.2. Write the secret to an OTP slot

Use either Yubico Authenticator or ykman, not both.

**In Yubico Authenticator:**

1. Open **Slots**, click the slot, and select **OATH-HOTP** under **Setup**.
2. Enter the **Base32** secret. It accepts the letters a–z and the digits 2–7, even length, up to 40 characters; a 20-byte secret is 32 characters.
3. The Enter keystroke is on by default. Click **Append** to turn it off if you don't want it.
4. Choose 6 or 8 digits.
5. Click **Save**, or **Overwrite** if the slot already holds a credential ([Yubico Authenticator: Slots](https://docs.yubico.com/software/yubikey/tools/authenticator/auth-guide/yubico-otp.html)).

**Or with ykman:**

**PowerShell (Windows):**

```powershell
# --- Edit these ---
$Slot         = 2                            # 1 = short touch, 2 = long touch
$Digits       = 6                            # 6 or 8; must match the Duo token type
$Base32Secret = 'PASTE_BASE32_SECRET_HERE'   # from 4.2.1
# ------------------
ykman otp hotp $Slot $Base32Secret --digits $Digits
Remove-Variable Base32Secret
```

**bash (Linux or macOS):**

```bash
# --- Edit these ---
SLOT=2                                     # 1 = short touch, 2 = long touch
DIGITS=6                                   # 6 or 8; must match the Duo token type
BASE32_SECRET='PASTE_BASE32_SECRET_HERE'   # from 4.2.1
# ------------------
ykman otp hotp "$SLOT" "$BASE32_SECRET" --digits "$DIGITS"
unset BASE32_SECRET
```

The counter starts at 0. Add `--no-enter` if the login form shouldn't submit by itself. To move this credential to the other slot later, follow 3.4 (Swap the OTP slots). The Duo token doesn't change.

#### 4.2.3. Import the token into Duo

1. Go to **Devices → Hardware Tokens** and click **Import Hardware Tokens**.
2. In **Token type**, choose **HOTP 6-digit**, or **HOTP 8-digit** if the key uses 8 digits.
3. In **CSV token data**, enter one token per line as `<serial number>,<HOTP secret key>[,<HOTP counter>]`, which is the format shown on the import page. Use `YK<serial>-HOTP` as the serial and the **hex** secret, for example `YK31234567-HOTP,3132333435363738393031323334353637383930`. The counter is optional and is assumed to be 0.
4. Click **Import Hardware Tokens**. The token appears in the Hardware Tokens list under that serial.

The serial uses the YubiKey's serial number: `YK<serial>-HOTP`, for example `YK31234567-HOTP` for YubiKey 31234567. `ykman info` and Yubico Authenticator show the serial number. The `-HOTP` suffix keeps it apart from a Yubico OTP token on the same key. If a key's serial number can't be read, choose another label that identifies the key. Serials can be up to 128 characters and should be unique across Duo customer accounts. The secret must be hex with no spaces. The fields match the Admin API's (`serial`, `secret`, `counter`): `POST /admin/v1/tokens` with `type=h6` (or `h8`).

#### 4.2.4. Attach the token to the user

1. Go to **Users → Users**, open the user, scroll to the **Hardware Tokens** table and click **Add Hardware Token**.
2. Pick the token by serial number (you can type to search), then click **Attach**.

#### 4.2.5. Test it

Sign in to a protected application. In the Universal Prompt, click **Other options** and choose the hardware token passcode option. Click in the passcode field and touch the key: a short touch for slot 1, a long touch for slot 2. The key types the code and, with Enter on, submits it; otherwise click **Verify**. The Authentication Log shows the factor as `hardware_token`.

### 4.3. OATH-HOTP in Yubico Authenticator

The secret is stored as an account in the YubiKey's OATH application. To sign in, the user opens Yubico Authenticator, clicks **Calculate** on the account and types the code. HOTP codes don't refresh on their own; each **Calculate** gives the next code.

Yubico Authenticator stores both TOTP and HOTP accounts. Authenticator codes for websites are usually TOTP, and **Time based** (TOTP) is the app's default when you add an account, so the Duo account must be set to **Counter based** (HOTP).

On a YubiKey 5 FIPS key with firmware 5.7 or 5.4.3, start with 4.3.1. On any other key, start with 4.3.2.

#### 4.3.1. Enable FIPS approved mode (YubiKey 5 FIPS keys)

YubiKey 5 FIPS keys need an OATH password for their OATH application to run in FIPS approved mode. What happens without one depends on the firmware ([Yubico: FIPS 140-3 Configuration](https://docs.yubico.com/hardware/yubikey/yk-tech-manual/fips-140-3-nist-requirement.html), [Yubico: FIPS Version Changes and Requirements Comparison](https://docs.yubico.com/hardware/yubikey/yk-tech-manual/yk5-fips-140-compare.html)):

- **Firmware 5.7 (FIPS 140-3): required and enforced.** The key ships with FIPS approved mode off, and its OATH application refuses to add accounts until the password is set.
- **Firmware 5.4.3 (FIPS 140-2 Level 2): required but not enforced.** The key, ykman and Yubico Authenticator let you add accounts without a password, and nothing warns you, but the OATH application isn't in FIPS approved mode until you set one.
- **Firmware 5.4.2 (FIPS 140-2 Level 1):** Yubico lists no OATH password requirement, only a secure channel when you write accounts over NFC.

Skip this step on keys that aren't YubiKey 5 FIPS keys.

**Check the key.** `ykman info` shows the firmware version. On a 5.7 key it also shows a **FIPS approved applications** list, where `OATH: False` means this step is still needed, and Yubico Authenticator shows the key as **FIPS capable** until then and **FIPS approved** after. Neither tool shows a FIPS status for 5.4 keys, so go by the firmware version.

**Choose the password.** Use at least 8 characters; letters, numbers and special characters are allowed. Yubico's documentation asks for an access code of at least 14 bytes. That limit applies to the key the YubiKey stores, not to the password you type: ykman and Yubico Authenticator turn the password into a 16-byte key, so an 8-character password meets it. On a 5.7 key the password can be changed but not removed; on a 5.4.3 key, removing it takes the OATH application out of FIPS approved mode. If the password is forgotten, the only way back is to reset the OATH application, which deletes every account on it.

**Set it over USB.** Over NFC, a 5.7 key accepts the password only through a secure channel (1.6), and Yubico's FIPS 140-2 guidance also calls for a secure channel when you write OATH data over NFC.

**With ykman:**

**PowerShell (Windows) or bash (Linux or macOS):** the same commands work in either shell.

```bash
ykman oath access change   # asks for the new password twice
ykman oath info            # check: FIPS approved: True, Password protection: enabled
```

**With Yubico Authenticator:**

1. Insert the YubiKey and open **Accounts**. On a 5.7 key without a password, **Add account** is unavailable and shows **Set a password**.
2. Under **Manage**, select **Set password**. In a narrow window, **Manage** is behind the menu icon at the upper right.
3. Enter the password in **New password** and **Confirm password**, then click **Save**.
4. **Add account** is now available. Continue with 4.3.2.

**After this step:** Yubico Authenticator asks for the password before it shows the accounts, and the user can select **Remember password** to store it on that computer. ykman commands ask for it too, or take it with `--password`. If you set the password before you hand over the key, give it to the user through a different channel, as with the FIDO2 PIN (2.5). The enrollment scripts (4.6) can set it for you.

**Remembering the password.** Both tools can store the OATH password on a computer so the user doesn't type it every time:

- **Yubico Authenticator:** the option is on the unlock screen, which appears only while the key is locked. Right after you set the password the app stays unlocked, so remove the YubiKey and insert it again (or restart the app) first. Then open **Accounts**, type the password under **Enter the OATH password for your YubiKey**, select the **Remember password** toggle next to **Unlock**, and click **Unlock**. If **OS Keystore unavailable** appears instead of the toggle, the computer has no credential store the app can use. To remove a remembered password, open **Manage password** and click **Clear saved password**; that button appears only while a password is remembered.
- **ykman:** run `ykman oath access remember`, or add `--remember` to a command that asks for the password. `ykman oath access forget` removes it (`--all` removes it for every key), and `ykman oath info` says whether it's remembered.

Neither tool stores the password itself. Each stores the 16-byte key derived from it, encrypted with a key held in the operating system's credential store: Windows Credential Manager, the macOS Keychain or the Linux Secret Service. If no credential store is available, remembering fails. Anyone who can use that computer account and has the YubiKey can then read codes without the password, so don't remember it on shared computers. Remembering changes nothing on the YubiKey, including its FIPS approved mode.

#### 4.3.2. Generate the secret and add the account

Neither Duo nor Yubico Authenticator generates this secret. Duo expects you to supply the seed for an imported token, and Yubico Authenticator's add-account form expects a secret provided by the service ([Yubico Authenticator: OATH](https://docs.yubico.com/software/yubikey/tools/authenticator/auth-guide/oath.html)). Use one of the three options below. Each one leaves the account on the key and gives you the secret in hex for Duo.

**Option A — your own secret, added in Yubico Authenticator or with ykman (any ykman 5.x).** Generate a 20-byte secret with one of these commands, the same ones as in 4.2.1. Each prints the secret in both encodings: hex for Duo and Base32 for the YubiKey.

**bash (Linux or macOS):**

```bash
python3 -c "import secrets,base64;k=secrets.token_bytes(20);print('HEX (Duo):       ',k.hex());print('BASE32 (YubiKey):',base64.b32encode(k).decode())"
```

**PowerShell (Windows)**, Windows PowerShell 5.1 or PowerShell 7:

```powershell
$bytes = New-Object byte[] 20
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($bytes); $rng.Dispose()
$alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
$bits = -join ($bytes | ForEach-Object { [Convert]::ToString($_, 2).PadLeft(8, '0') })
$b32 = -join (0..([math]::Ceiling($bits.Length / 5) - 1) | ForEach-Object {
    $alphabet[[Convert]::ToInt32($bits.Substring($_ * 5, [math]::Min(5, $bits.Length - $_ * 5)).PadRight(5, '0'), 2)]
})
$hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
"HEX (Duo):        $hex"
"BASE32 (YubiKey): $b32"
```

Keep the hex value for Duo (4.3.3). Then add the account with either the app or ykman, not both.

In Yubico Authenticator:

1. Click **Add account**.
2. Enter issuer `Duo`, the username as the account name, and the **Base32** secret.
3. In the options under the secret, change the type from **Time based** (TOTP, the default) to **Counter based** (HOTP). Keep **SHA-1** and **6 digits** (choose 8 only for an HOTP 8-digit Duo token). **Require touch** is optional.
4. Click **Save**.

Or with ykman:

**PowerShell (Windows):**

```powershell
# --- Edit these ---
$UserName     = 'jsmith'                     # account name on the YubiKey (use the user's Duo username)
$Issuer       = 'Duo'                        # label shown in Yubico Authenticator
$Digits       = 6                            # 6 or 8; must match the Duo token type
$Base32Secret = 'PASTE_BASE32_SECRET_HERE'   # from the commands above
# ------------------
ykman oath accounts add --oath-type HOTP --digits $Digits --algorithm SHA1 --counter 0 --issuer $Issuer --touch $UserName $Base32Secret
ykman oath accounts list --oath-type
Remove-Variable Base32Secret
```

**bash (Linux or macOS):**

```bash
# --- Edit these ---
USER_NAME=jsmith                           # account name on the YubiKey (use the user's Duo username)
ISSUER=Duo                                 # label shown in Yubico Authenticator
DIGITS=6                                   # 6 or 8; must match the Duo token type
BASE32_SECRET='PASTE_BASE32_SECRET_HERE'   # from the commands above
# ------------------
ykman oath accounts add --oath-type HOTP --digits "$DIGITS" --algorithm SHA1 --counter 0 --issuer "$ISSUER" --touch "$USER_NAME" "$BASE32_SECRET"
ykman oath accounts list --oath-type
unset BASE32_SECRET
```

**Option B — ykman generates the secret while it adds the account (ykman 5.9.0 or later).** This one command creates a random 20-byte secret, writes the HOTP account to the YubiKey and prints the secret in Base32.

**PowerShell (Windows):**

```powershell
# --- Edit these ---
$UserName = 'jsmith'   # account name on the YubiKey (use the user's Duo username)
$Issuer   = 'Duo'      # label shown in Yubico Authenticator
$Digits   = 6          # 6 or 8; must match the Duo token type (HOTP 6-digit or 8-digit)
# ------------------
ykman oath accounts add --oath-type HOTP --digits $Digits --algorithm SHA1 --counter 0 --issuer $Issuer --touch --generate $UserName
```

**bash (Linux or macOS):**

```bash
# --- Edit these ---
USER_NAME=jsmith   # account name on the YubiKey (use the user's Duo username)
ISSUER=Duo         # label shown in Yubico Authenticator
DIGITS=6           # 6 or 8; must match the Duo token type (HOTP 6-digit or 8-digit)
# ------------------
ykman oath accounts add --oath-type HOTP --digits "$DIGITS" --algorithm SHA1 --counter 0 --issuer "$ISSUER" --touch --generate "$USER_NAME"
```

Example output (your secret will differ):

```text
OATH account added.
Generated credential secret (base32): JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP
```

- `--generate` requires ykman 5.9.0 or later; 5.8.0 and earlier don't have it. Check yours with `ykman --version`.
- You can't use `--generate` together with a SECRET argument. If an account with the same name already exists, ykman asks before overwriting it.
- Because the key generates the secret, it never appears on a command line. The hex conversion below does put it on one, so clear your shell history afterward or close that session.

Convert the Base32 secret to hex for Duo:

**bash (Linux or macOS):**

```bash
# --- Edit these ---
BASE32_SECRET='PASTE_BASE32_SECRET_HERE'   # the Base32 secret Option B printed
# ------------------
python3 -c "import base64,sys;s=sys.argv[1].upper().replace(' ','');print(base64.b32decode(s+'='*(-len(s)%8)).hex())" "$BASE32_SECRET"
unset BASE32_SECRET
```

**PowerShell (Windows):**

```powershell
# --- Edit these ---
$Base32Secret = 'PASTE_BASE32_SECRET_HERE'   # the Base32 secret Option B printed
# ------------------
$b32 = $Base32Secret.ToUpper().Replace(' ', '').TrimEnd('=')
$alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
$bits = -join ($b32.ToCharArray() | ForEach-Object {
    $i = $alphabet.IndexOf($_)
    if ($i -lt 0) { throw "Not a Base32 character: $_" }
    [Convert]::ToString($i, 2).PadLeft(5, '0')
})
-join (0..([math]::Floor($bits.Length / 8) - 1) | ForEach-Object {
    [Convert]::ToByte($bits.Substring($_ * 8, 8), 2).ToString('x2')
})
Remove-Variable Base32Secret, b32, bits
```

**If ykman says `Error: No such option: --generate`**, it's older than 5.9.0. You have two options:

- Install a current Windows build: the `yubikey-manager-<version>-win64.msi` file from [Yubico's release page](https://developers.yubico.com/yubikey-manager/Releases/). Files with `-qt` in the name are the retired GUI, so don't use those. Then check with `ykman --version`.
- Use Option A or Option C, which work with any ykman 5.x.

**Option C — PowerShell, one step (any ykman 5.x).** Run it in a PowerShell window (Windows) with the YubiKey connected. It generates the secret, adds the HOTP account to the key and prints the Duo import line, with the token named after the YubiKey's serial number, for example `YK31234567-HOTP`. `scripts/powershell/Add-HotpOathAccount.ps1` does the same. Edit the variables first:

```powershell
# --- Edit these ---
$UserName     = 'jsmith'       # account name on the YubiKey (use the user's Duo username)
$Issuer       = 'Duo'          # label shown in Yubico Authenticator
$Digits       = 6              # 6 or 8; must match the Duo token type (HOTP 6-digit or 8-digit)
$SerialFormat = 'YK{0}-HOTP'   # Duo serial; {0} = the YubiKey serial number
$TokenSerial  = ''             # leave empty to use $SerialFormat; set a serial only if the key's serial can't be read
$Reader       = ''             # NFC: part of the NFC reader's name (ykman list --readers); '' = USB
# ------------------
$dev = @(); if ($Reader) { $dev = @('--reader', $Reader) }
if (-not $TokenSerial) {
    if ($Reader) {
        $m = [regex]::Match((ykman @dev info | Out-String), 'Serial number:\s*(\d+)')
        if (-not $m.Success) { throw "No YubiKey with a readable serial number on reader '$Reader', or set `$TokenSerial." }
        $serial = $m.Groups[1].Value
    } else {
        $serials = @(ykman list --serials | Where-Object { $_.Trim() })
        if ($serials.Count -ne 1) { throw "Connect exactly one YubiKey ($($serials.Count) serial numbers found), or set `$TokenSerial." }
        $serial = $serials[0].Trim()
    }
    $TokenSerial = $SerialFormat -f $serial
}
$bytes = New-Object byte[] 20
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($bytes); $rng.Dispose()
$alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
$bits = -join ($bytes | ForEach-Object { [Convert]::ToString($_, 2).PadLeft(8, '0') })
$b32 = -join (0..([math]::Ceiling($bits.Length / 5) - 1) | ForEach-Object {
    $alphabet[[Convert]::ToInt32($bits.Substring($_ * 5, [math]::Min(5, $bits.Length - $_ * 5)).PadRight(5, '0'), 2)]
})
$hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
ykman @dev oath accounts add --oath-type HOTP --digits $Digits --algorithm SHA1 --counter 0 --issuer $Issuer --touch $UserName $b32
if ($LASTEXITCODE -ne 0) { throw 'ykman oath accounts add failed, so there is nothing to import into Duo.' }
"Duo import line (HOTP $Digits-digit): $TokenSerial,$hex"
Remove-Variable bytes, bits, b32, hex
```

The secret goes to ykman in a variable, so nobody types or pastes it. PowerShell's history records the variable name, not the value. Copy the printed Duo import line into Duo's **CSV token data** box (4.3.3) before you close the window. The last line clears the secret from the session.

**Check the account type.** Whichever option you used, `ykman oath accounts list --oath-type` should show the account as HOTP. If it shows TOTP, the account was added as **Time based**: delete it and add it again as **Counter based**.

**OATH password:** required on FIPS 140-3 keys (4.3.1). On other keys it's optional, and you set it the same way. Once it's set, Yubico Authenticator asks for it before it shows codes, and ykman asks for it or takes it with `--password`.

#### 4.3.3. Import the token into Duo

1. Go to **Devices → Hardware Tokens** and click **Import Hardware Tokens**.
2. In **Token type**, choose **HOTP 6-digit**, or **HOTP 8-digit** if the key uses 8 digits.
3. In **CSV token data**, enter one token per line as `<serial number>,<HOTP secret key>[,<HOTP counter>]`, which is the format shown on the import page. Use `YK<serial>-HOTP` as the serial and the **hex** secret, for example `YK31234567-HOTP,3132333435363738393031323334353637383930`. The counter is optional and is assumed to be 0.
4. Click **Import Hardware Tokens**. The token appears in the Hardware Tokens list under that serial.

Serial and API details are the same as for touch-to-type (4.2.3).

#### 4.3.4. Attach the token to the user

1. Go to **Users → Users**, open the user, scroll to the **Hardware Tokens** table and click **Add Hardware Token**.
2. Pick the token by serial number (you can type to search), then click **Attach**.

#### 4.3.5. Test it

Sign in to a protected application. In the Universal Prompt, click **Other options** and choose the hardware token passcode option. In Yubico Authenticator, enter the OATH password if the key has one, click **Calculate** on the `Duo` account (touch the key if **Require touch** is on), type the code, and click **Verify**. The Authentication Log shows the factor as `hardware_token`.

### 4.4. Resynchronize when codes stop working

This applies to both methods.

1. Go to **Devices → Hardware Tokens**, click the serial and click **Resync Token**.
2. Generate three codes in a row: touch the key three times (touch-to-type), or click **Calculate** three times (Yubico Authenticator). Enter them as the 1st, 2nd and 3rd code.
3. Click **Resync Hardware Token**.

API: `POST /admin/v1/tokens/[token_id]/resync` with `code1`, `code2` and `code3`. Only HOTP and Duo D100 tokens can be resynced.

### 4.5. TOTP variant (not recommended)

The import drop-down also offers TOTP types, with the format `<serial>,<hex secret>[,<time step>]`. The time step is optional and is assumed to be 30 seconds. Duo doesn't recommend TOTP, and imported TOTP tokens can't be resynced. The Admin API's create call accepts only `h6`, `h8` and `yk`, so you can only import TOTP tokens in the Admin Panel. On the YubiKey, leave out `--oath-type`; TOTP with a 30-second period is the default.

### 4.6. Scripted enrollment for Yubico OTP and OATH-HOTP (single key or bulk)

These scripts handle the whole enrollment for each key. They program the YubiKey with ykman, import the token into Duo through the Admin API, and attach it to the user. You choose the method once: Yubico OTP (section 3), OATH-HOTP touch-to-type (4.2) or OATH-HOTP in Yubico Authenticator (4.3).

**Before you start:**

- You need an Admin API application with **Grant resource - Read** and **Grant resource - Write** (setup steps in 6.3).
- ykman 5.x must be on the PATH. The Python script also needs `pip install duo_client`.
- Run the scripts from your working folder; the results CSV is written there.
- The scripts can't answer ykman prompts, so they pass the OATH password to ykman themselves. For OATH-HOTP in Yubico Authenticator, set the OATH password variable (`$OathPassword` or `OATH_PASSWORD`), or leave it empty and the script asks for it once per run, only if a key needs one.
- To program keys on an NFC reader instead of USB, set the reader variable (`$Reader` or `READER`) to part of the reader's name. The prompts then ask you to place each key on the reader (see 1.6).

**Scenario 1: one key.** Set the username variable, leave the bulk CSV variable empty, and run the script. When it asks, connect only that user's YubiKey and press Enter.

**Scenario 2: many keys in bulk.** Create a CSV file with a `username` header and one Duo username per line, then set the bulk CSV variable to its path. For each user, the script asks you to connect only that user's YubiKey, enrolls it, then asks you to remove it. Type `s` to skip a user or `q` to stop.

```csv
username
jsmith
mlee
akhan
```

**For each key, the script:**

1. Looks up the Duo user, and stops if the user doesn't exist.
2. Checks that exactly one YubiKey is connected and reads its serial number.
3. Stops if the OTP slot, or the OATH account `Duo:<username>`, is already programmed, unless overwrite is turned on.
4. For OATH-HOTP in Yubico Authenticator, uses the OATH password: unlocks a key that already has one, and sets it on a key that has none when the password variable is set or when the key is a FIPS 140-3 key (4.3.1). On 5.4.3 keys, set the password variable, because ykman doesn't report their FIPS status.
5. Generates new secrets in memory and programs the key.
6. Creates the token in Duo (`POST /admin/v1/tokens`). The token serial comes from the serial format variables, which default to `YK<serial>-OTP` for Yubico OTP and `YK<serial>-HOTP` for HOTP.
7. Attaches the token to the user (`POST /admin/v1/users/[user_id]/tokens`).
8. Adds a row to the results CSV with the username, YubiKey serial, Duo token type, serial and ID, and status. It never writes secrets.

Things to know:

- Secrets exist only in memory and are passed to ykman for that one call. While ykman runs, its arguments (including the new secret and the OATH password) are visible to other processes on the same computer, so run the scripts on a trusted admin workstation.
- If a key fails at the Duo step, it has already been programmed. Fix the cause, then run the script again for that user with overwrite turned on.
- Duo rejects a token serial that already exists (error 40003), for example when the same YubiKey is enrolled twice. Delete the old token first (6.2 or 6.3), or change the serial format.
- The scripts don't set OTP slot access codes. On FIPS 140-2 Level 2 keys (firmware 5.4.3), set them afterwards (3.1).

**Python (Windows, Linux or macOS).** Install the client library once with `pip install duo_client` (on Windows: `py -m pip install duo_client`). Save the script as `enroll_duo_otp_token.py` in your working folder and edit the variables. Then run `python3 enroll_duo_otp_token.py` from a terminal opened in that folder (on Windows: `py enroll_duo_otp_token.py`).

```python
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
```

**PowerShell (Windows).** No modules needed; works in Windows PowerShell 5.1 and PowerShell 7. Save the script as `Add-DuoOtpToken.ps1` in your working folder and edit the variables. Then run `.\Add-DuoOtpToken.ps1` from a PowerShell window opened in that folder.

```powershell
<#
.SYNOPSIS
  Program YubiKeys for Duo OTP (Yubico OTP or OATH-HOTP), import the tokens into Duo and attach them to users.
  Single key: set $UserName and leave $BulkCsv empty. Bulk: set $BulkCsv to a CSV file with a 'username' column.
  The YubiKey can be connected over USB or placed on an NFC reader (set $Reader).
  Requires ykman 5.x on the PATH. Works in Windows PowerShell 5.1 and PowerShell 7. No modules required.
#>

# --- Edit these ---
$DuoIkey          = 'DIXXXXXXXXXXXXXXXXXX'           # Admin API integration key
$DuoSkey          = ''                               # Admin API secret key; leave empty to be prompted (recommended)
$DuoApiHost       = 'api-xxxxxxxx.duosecurity.com'   # Admin API hostname
$Method           = 'YubicoOTP'                      # YubicoOTP = Yubico OTP in an OTP slot (Duo type yk)
                                                     # HotpSlot  = OATH-HOTP touch-to-type (OTP slot)
                                                     # HotpOath  = OATH-HOTP in Yubico Authenticator (OATH application)
$Slot             = 2                                # YubicoOTP and HotpSlot: 1 = short touch, 2 = long touch
$Digits           = 6                                # HOTP code length: 6 or 8 (Duo token type h6 or h8)
$Issuer           = 'Duo'                            # HotpOath: issuer label shown in Yubico Authenticator
$RequireTouch     = $true                            # HotpOath: require a touch to generate each code
$OathPassword     = ''                               # HotpOath: OATH password, at least 8 characters; needed for FIPS approved mode on FIPS keys
                                                     # '' = ask only when a key needs one (it has a password, or it's a FIPS 140-3 key)
$OtpSerialFormat  = 'YK{0}-OTP'                      # Duo serial for Yubico OTP tokens; {0} = the YubiKey serial number
$HotpSerialFormat = 'YK{0}-HOTP'                     # Duo serial for HOTP tokens; {0} = the YubiKey serial number
$Overwrite        = $false                           # $false = stop if the slot or OATH account is already programmed
$Reader           = ''                               # NFC: part of the NFC reader's name (ykman list --readers); '' = USB
$UserName         = 'jsmith'                         # single-key mode: Duo username to enroll
$BulkCsv          = ''                               # bulk mode: CSV file with a 'username' column; '' = single-key mode
$ResultsCsv       = '.\duo-enrollment-results.csv'   # log of what was done (no secrets); appended on every run
# ------------------

if (($Method -notin 'YubicoOTP', 'HotpSlot', 'HotpOath') -or ($Digits -notin 6, 8) -or ($Slot -notin 1, 2)) {
    throw 'Check $Method (YubicoOTP, HotpSlot, HotpOath), $Digits (6 or 8) and $Slot (1 or 2).'
}
if (-not $DuoSkey) {
    $secure = Read-Host 'Admin API secret key' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $DuoSkey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function ConvertTo-Hex([byte[]]$Bytes) { -join ($Bytes | ForEach-Object { $_.ToString('x2') }) }

function ConvertTo-ModHex([byte[]]$Bytes) {
    $m = 'cbdefghijklnrtuv'
    -join ($Bytes | ForEach-Object { $m[$_ -shr 4]; $m[$_ -band 15] })
}

function ConvertTo-Base32([byte[]]$Bytes) {
    $alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
    $bits = -join ($Bytes | ForEach-Object { [Convert]::ToString($_, 2).PadLeft(8, '0') })
    -join (0..([math]::Ceiling($bits.Length / 5) - 1) | ForEach-Object {
        $alphabet[[Convert]::ToInt32($bits.Substring($_ * 5, [math]::Min(5, $bits.Length - $_ * 5)).PadRight(5, '0'), 2)]
    })
}

function New-RandomBytes([int]$Count) {
    $bytes = New-Object byte[] $Count
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($bytes); $rng.Dispose()
    , $bytes
}

function Invoke-Ykman([string[]]$YkArgs) {
    # Runs ykman; on failure reports the subcommand only, because the arguments can contain secrets.
    $out = & ykman @YkArgs 2>&1 | ForEach-Object { "$_" }
    if ($LASTEXITCODE -ne 0) {
        $name = if ($YkArgs[0] -in '--device', '--reader') { $YkArgs[2..3] -join ' ' } else { $YkArgs[0..1] -join ' ' }
        throw "ykman $name failed: $($out -join ' ')"
    }
    $out -join "`n"
}

function Read-Plain([string]$Prompt) {
    $secure = Read-Host $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

$script:OathPw = $OathPassword
function Get-OathPassword([string[]]$Dev) {
    # Returns the OATH password for this key, or $null if it has none and needs none. A key without a password
    # gets one when $OathPassword is set, or when it's a FIPS key that isn't in FIPS approved mode yet
    # (FIPS 140-3 keys refuse new OATH accounts until a password is set).
    $status = Invoke-Ykman ($Dev + @('oath', 'info'))
    $hasPassword = $status -match 'Password protection:\s*enabled'
    $needsPassword = $status -match 'FIPS approved:\s*False'
    if (-not ($hasPassword -or $needsPassword -or $OathPassword)) { return $null }
    if (-not $script:OathPw) {
        $script:OathPw = Read-Plain '  OATH password (used for every key in this run)'
        if (-not $hasPassword -and (Read-Plain '  Confirm the OATH password') -ne $script:OathPw) {
            $script:OathPw = ''
            throw "The OATH passwords don't match."
        }
    }
    if (-not $hasPassword) {
        if ($script:OathPw.Length -lt 8) { $script:OathPw = ''; throw 'The OATH password must be at least 8 characters.' }
        $null = Invoke-Ykman ($Dev + @('oath', 'access', 'change', '--new-password', $script:OathPw))
    }
    $script:OathPw
}

function Invoke-DuoAdminApi {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('GET', 'POST', 'DELETE')][string]$Method,
        [Parameter(Mandatory = $true)][string]$Path,
        [hashtable]$Query = @{},
        [hashtable]$Body = @{}
    )
    # Duo v5 signing. GET/DELETE parameters go in the query string; POST parameters go in a JSON body.
    $date = [DateTime]::UtcNow.ToString('ddd, dd MMM yyyy HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) + ' -0000'
    $sha = [Security.Cryptography.SHA512]::Create()
    $qs = ''
    $bodyBytes = [byte[]]@()
    if ($Method -eq 'POST') {
        $bkeys = [string[]]@($Body.Keys); [Array]::Sort($bkeys, [StringComparer]::Ordinal)
        $json = '{' + (($bkeys | ForEach-Object { (ConvertTo-Json $_) + ':' + (ConvertTo-Json ([string]$Body[$_])) }) -join ',') + '}'
        $bodyBytes = [Text.Encoding]::UTF8.GetBytes($json)
    } else {
        $qkeys = [string[]]@($Query.Keys); [Array]::Sort($qkeys, [StringComparer]::Ordinal)
        $qs = ($qkeys | ForEach-Object { [Uri]::EscapeDataString($_) + '=' + [Uri]::EscapeDataString([string]$Query[$_]) }) -join '&'
    }
    $bodyHash = ConvertTo-Hex $sha.ComputeHash($bodyBytes)
    $headersHash = ConvertTo-Hex $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("x-duo-date`0$date"))
    $canon = @($date, $Method.ToUpper(), $DuoApiHost.ToLower(), $Path, $qs, $bodyHash, $headersHash) -join "`n"
    $hmac = [Security.Cryptography.HMACSHA512]::new([Text.Encoding]::UTF8.GetBytes($DuoSkey))
    $sig = ConvertTo-Hex $hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($canon))
    $headers = @{ 'X-Duo-Date' = $date; 'Authorization' = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${DuoIkey}:$sig")) }
    $uri = "https://$DuoApiHost$Path"
    if ($qs) { $uri += "?$qs" }
    try {
        if ($Method -eq 'POST') {
            Invoke-RestMethod -Method POST -Uri $uri -Headers $headers -ContentType 'application/json' -Body $bodyBytes
        } else {
            Invoke-RestMethod -Method $Method -Uri $uri -Headers $headers
        }
    } catch {
        $detail = if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { $_.Exception.Message }
        throw "Duo API $Method $Path failed: $detail"
    }
}

function Add-DuoOtpTokenForUser([string]$User) {
    $duoUser = @((Invoke-DuoAdminApi -Method GET -Path '/admin/v1/users' -Query @{ username = $User }).response) | Select-Object -First 1
    if (-not $duoUser) { throw "No Duo user named '$User'." }

    if ($Reader) {
        # NFC: ykman list doesn't show keys on an NFC reader, so read the serial with ykman info
        $dev = @('--reader', $Reader)
        $m = [regex]::Match((Invoke-Ykman ($dev + @('info'))), 'Serial number:\s*(\d+)')
        if (-not $m.Success) { throw "No YubiKey with a readable serial number on reader '$Reader'." }
        $yk = $m.Groups[1].Value
    } else {
        $serials = @((Invoke-Ykman @('list', '--serials')) -split "`n" | Where-Object { $_.Trim() })
        if ($serials.Count -ne 1) { throw "Connect exactly one YubiKey ($($serials.Count) found)." }
        $yk = $serials[0].Trim()
        $dev = @('--device', $yk)
    }

    if ($Method -in 'YubicoOTP', 'HotpSlot' -and -not $Overwrite) {
        if ((Invoke-Ykman ($dev + @('otp', 'info'))) -match "Slot ${Slot}: programmed") {
            throw "Slot $Slot on YubiKey $yk is already programmed (set `$Overwrite = `$true to replace it)."
        }
    }

    if ($Method -eq 'YubicoOTP') {
        $serialBytes = [BitConverter]::GetBytes([uint32]$yk); [Array]::Reverse($serialBytes)
        $publicId = ConvertTo-ModHex ([byte[]](@(0xff, 0x00) + $serialBytes))
        $privateId = ConvertTo-Hex (New-RandomBytes 6)
        $aesKey = ConvertTo-Hex (New-RandomBytes 16)
        $null = Invoke-Ykman ($dev + @('otp', 'yubiotp', "$Slot", '--public-id', $publicId, '--private-id', $privateId, '--key', $aesKey, '--force'))
        $duoType = 'yk'; $tokenSerial = $OtpSerialFormat -f $yk
        $body = @{ type = 'yk'; serial = $tokenSerial; private_id = $privateId; aes_key = $aesKey }
    } else {
        $secret = New-RandomBytes 20
        $b32 = ConvertTo-Base32 $secret
        if ($Method -eq 'HotpOath') {
            $pw = Get-OathPassword $dev
            $pwArgs = @(); if ($pw) { $pwArgs = @('--password', $pw) }
            $accounts = (Invoke-Ykman ($dev + @('oath', 'accounts', 'list') + $pwArgs)) -split "`n" | ForEach-Object { $_.Trim() }
            if (-not $Overwrite -and $accounts -contains "${Issuer}:$User") {
                throw "OATH account ${Issuer}:$User already exists on YubiKey $yk."
            }
            $touch = @(); if ($RequireTouch) { $touch = @('--touch') }
            $null = Invoke-Ykman ($dev + @('oath', 'accounts', 'add', '--oath-type', 'HOTP', '--digits', "$Digits", '--algorithm', 'SHA1',
                    '--counter', '0', '--issuer', $Issuer, '--force') + $pwArgs + $touch + @($User, $b32))
        } else {
            $null = Invoke-Ykman ($dev + @('otp', 'hotp', "$Slot", $b32, '--digits', "$Digits", '--force'))
        }
        $duoType = "h$Digits"; $tokenSerial = $HotpSerialFormat -f $yk
        $body = @{ type = $duoType; serial = $tokenSerial; secret = (ConvertTo-Hex $secret); counter = '0' }
    }

    $token = (Invoke-DuoAdminApi -Method POST -Path '/admin/v1/tokens' -Body $body).response
    $null = Invoke-DuoAdminApi -Method POST -Path "/admin/v1/users/$($duoUser.user_id)/tokens" -Body @{ token_id = $token.token_id }
    [pscustomobject]@{ YubiKeySerial = $yk; DuoType = $duoType; TokenSerial = $tokenSerial; TokenId = $token.token_id }
}

function Write-Result([string]$User, [string]$Status, [string]$Message, $R) {
    [pscustomobject]@{
        Timestamp = (Get-Date).ToString('s'); UserName = $User; Method = $Method
        YubiKeySerial = $R.YubiKeySerial; DuoType = $R.DuoType; TokenSerial = $R.TokenSerial; TokenId = $R.TokenId
        Status = $Status; Message = $Message
    } | Export-Csv -LiteralPath $ResultsCsv -Append -NoTypeInformation
}

if ($BulkCsv) {
    $users = @(Import-Csv -LiteralPath $BulkCsv | ForEach-Object { "$($_.username)".Trim() } | Where-Object { $_ })
} else {
    $users = @($UserName)
}

$connect = if ($Reader) { 'Place the YubiKey for' } else { 'Connect ONLY the YubiKey for' }
$i = 0
foreach ($u in $users) {
    $i++
    $answer = Read-Host "[$i/$($users.Count)] $connect '$u', then press Enter (s = skip, q = quit)"
    if ($answer -eq 'q') { break }
    if ($answer -eq 's') { Write-Result $u 'skipped' '' $null; continue }
    try {
        $r = Add-DuoOtpTokenForUser $u
        Write-Result $u 'enrolled' '' $r
        "  Enrolled: $u <- YubiKey $($r.YubiKeySerial), Duo token $($r.DuoType) $($r.TokenSerial)"
    } catch {
        Write-Result $u 'failed' "$($_.Exception.Message)" $null
        Write-Warning "FAILED: ${u}: $($_.Exception.Message)"
    }
    if ($users.Count -gt 1) { $null = Read-Host "  Remove the YubiKey for '$u', then press Enter" }
}
```

After a run, check the results CSV and confirm the tokens under **Devices → Hardware Tokens**. Then test a sign-in for at least one user (3.7, 4.2.5 or 4.3.5).

## 5. Enforcing YubiKeys

To enforce YubiKeys, create a custom policy whose Authentication methods allow only YubiKey methods. Apply it to a user group or application, and only after those users have enrolled. Disallowing a method also stops users from self-enrolling it ([Policy & Control](https://duo.com/docs/policy)). This needs Essentials or higher, so the trial works but Duo Free does not.

### 5.1. Pick the target method set

| Goal | Allow in Authentication methods | Turn off |
| --- | --- | --- |
| YubiKey FIDO2 only (phishing-resistant) | Roaming authenticator, plus Require user verification | Platform authenticator, Duo Mobile Push, Duo Desktop authentication, Duo Mobile passcode, SMS passcode, Phone callback, Hardware tokens |
| Any YubiKey method (FIDO2 or OTP) | Roaming authenticator, Hardware tokens | Platform authenticator, Duo Mobile Push, Duo Desktop authentication, Duo Mobile passcode, SMS passcode, Phone callback |
| OTP only (apps that can't show the browser prompt) | Hardware tokens | Everything else |

**Bypass code** is a separate choice. Leave it on if you want admins to be able to issue emergency codes, or turn it off for the strictest setup. Codes only exist if an admin generates them.

Known gaps in what policy can enforce:

- **Hardware tokens** allows any OTP token attached to the user, not just YubiKeys. You control this through what you import and attach.
- **Roaming authenticator** also covers phone passkeys registered by QR code. Duo's policy docs (as of Dec 2026) describe no AAGUID or attestation allow-list. To keep only YubiKeys, audit each credential's `aaguid`, `transports` (watch for `hybrid`) and `registered_as` through the Admin API. Then delete anything that isn't a YubiKey.

### 5.2. Create the policy

1. Go to **Policies** and click **+ Add Policy**. Name it, for example "YubiKey Required".
2. Click **Authentication methods**, switch on **Add**, and set the checkboxes from 5.1.
3. Optional, in the same policy: add **Remembered devices** and turn it off or shorten it for these apps. This needs Essentials or higher.
4. Click **Save**.

### 5.3. Apply it

- **To a user group (all applications):** on **Policies**, click **Actions → Apply**, choose **User-Group policy**, select the group, set the order, then click **Apply**.
- **To one application:** on the application's page, find **Application policy**, click **Apply a policy to all users**, choose the policy, then click **Apply Policy**.
- **To a group within one application:** on the application's page, use **Application-Group policies** → **Apply a policy to groups of users**.

Precedence from highest to lowest is application-group, application, user-group, then Global. For each setting, the higher-precedence policy wins.

### 5.4. Roll out without locking anyone out

1. **Add before you take away.** Allow Roaming authenticator and/or Hardware tokens alongside the existing methods for the pilot group.
2. **Enroll.** Users self-register FIDO2 keys, and admins import and attach OTP/HOTP tokens.
3. **Check coverage.** Export **Devices → Passkeys** and **Devices → Hardware Tokens**, or use the API. Make sure every pilot user has a YubiKey method.
4. **Restrict.** Apply the YubiKey-only policy to the pilot group.
5. **Watch.** Review the Authentication Log for denied attempts, fix them, then add more groups.
6. **Keep a break-glass path.** Keep at least two Owner admins with their own admin passkeys or tokens.

Users in **Bypass** status skip Duo MFA and every policy restriction, so check user status before you assume a policy is working. Bypass doesn't skip Duo Passwordless.

### 5.5. New User policy

- **Require enrollment:** unenrolled users go through inline self-enrollment and can only pick allowed methods. This is the default for new applications. It fits FIDO2.
- **Block access:** users must be enrolled before their first login. It fits admin-imported OTP tokens and admin-enrolled keys.

### 5.6. Self-service portal policy

The default self-service policy allows only Verified Duo Push, platform authenticators and roaming authenticators. Users whose only method is an OTP/HOTP token therefore can't get into **Manage devices**. For those users, add **Hardware tokens** to the policy under **Policies → Self-Service Portal**. In a YubiKey-only setup, also remove Verified Duo Push from that policy ([Self-Service Portal](https://duo.com/docs/self-service-portal)).

## 6. Removing YubiKeys from a user

Removal works differently for each method. You delete passkeys per user. You can detach an OTP/HOTP token from one user, in the Admin Panel or through the Admin API, or delete it from Duo entirely, which removes it from every user. Any removal ends that user's remembered-device sessions for browser apps, so they must authenticate again ([Manage Authentication Devices](https://duo.com/docs/administration-devices)).

### 6.1. FIDO2 security keys (passkeys)

**Admin Panel:**

1. Go to **Users → Users**, open the user, and scroll to the **Passkeys** table.
2. Click the trash icon next to the key and confirm.

Or go to **Devices → Passkeys**, find the row, click the trash can icon, and confirm. Only an Owner can delete a passkey that belongs to another admin.

**Admin API:**

```text
GET    /admin/v1/users/[user_id]/webauthncredentials      -> note the webauthnkey
DELETE /admin/v1/webauthncredentials/[webauthnkey]
```

Deleting needs the "Grant resource - Write" permission, or "Grant administrators - Write" for an admin's credential ([Admin API](https://duo.com/docs/adminapi)).

**User self-service:** **Other options → Manage devices → Edit → Remove**. Users can't delete their only device ([Universal Prompt guide](https://guide.duo.com/universal-prompt)).

**On the YubiKey itself**, before you give it to someone else: a discoverable (passwordless) credential stays on the key until you delete it. List them with `ykman fido credentials list` and delete with `ykman fido credentials delete <credential_id>`. To wipe all FIDO2 credentials and the PIN, run `ykman fido reset`. That also breaks every other FIDO2 service registered on the key. On Windows, run these ykman fido commands in a PowerShell window opened as Administrator.

### 6.2. OTP and HOTP hardware tokens

| Goal | Admin Panel | Admin API |
| --- | --- | --- |
| Take the token off one user and keep it in inventory | On the user's page: **Users → Users** → the user → **Hardware Tokens** table → trash icon next to the token. Or on the token's page: **Devices → Hardware Tokens** → serial → **Users** table → trash icon next to the user. Either way the token comes off that user only; deleting the token itself is a separate action. | `DELETE /admin/v1/users/[user_id]/tokens/[token_id]` |
| Take it off every user and delete it | **Devices → Hardware Tokens** → click the serial number to open the token's properties page → **Delete Hardware Token** (top right, next to **Resync Token**) → confirm. Duo removes the token from every user it was attached to immediately. If the token is attached to an administrator, the button doesn't work: its tooltip says the token is in use by administrators. Remove it from each admin first (last row), then delete it. | `DELETE /admin/v1/tokens/[token_id]` |
| User removes it themselves | **Manage devices → Edit → Remove**. Users can remove hardware tokens but can't add them | — |
| Take it off an admin account | **Users → Administrators → Administrators** → the admin → **Secondary authentication** section → click the **x** on the right side of the token box → **Save Changes**. Duo requires this before you can delete a token that's attached to an admin. Only an Owner can attach a token to an administrator; the token's properties page lists those admins in its **Administrators** table. | — |

To find a `token_id`, call `GET /admin/v1/tokens?type=yk&serial=<serial>` (`type` is required when you pass `serial`), or `GET /admin/v1/users/[user_id]/tokens`. Before deleting a token, make sure the affected users have another way to authenticate. Duo D100 tokens bought from Duo can't be deleted.

**Clean the YubiKey before reissuing it:**

**PowerShell (Windows):**

```powershell
# --- Edit these ---
$Slot     = 2          # OTP slot that holds the Yubico OTP or HOTP credential
$UserName = 'jsmith'   # OATH account name; must match exactly one account on the key
# ------------------
ykman otp delete $Slot
ykman oath accounts delete $UserName
```

**bash (Linux or macOS):**

```bash
# --- Edit these ---
SLOT=2             # OTP slot that holds the Yubico OTP or HOTP credential
USER_NAME=jsmith   # OATH account name; must match exactly one account on the key
# ------------------
ykman otp delete "$SLOT"
ykman oath accounts delete "$USER_NAME"
```

If a slot has an access code, run `ykman otp --access-code <code> delete <slot>` instead. If the key has an OATH password, ykman asks for it, or add `--password`. On a FIPS 140-3 key the password can't be removed: before you reissue the key, run `ykman oath reset`, which deletes every OATH account and the password, then set a new password for the next user (4.3.1).

Never reuse a seed. Program new secrets and import a new token for the next user.

### 6.3. Remove OTP and HOTP tokens with the Admin API

The Admin API can list a user's hardware tokens, then either detach one from that user (`DELETE /admin/v1/users/[user_id]/tokens/[token_id]`) or delete it from Duo entirely (`DELETE /admin/v1/tokens/[token_id]`). The scripts below do both, for YubiKey AES (Yubico OTP) and HOTP tokens ([Admin API](https://duo.com/docs/adminapi)).

**Set up the Admin API application (one time, Owner role):**

1. In the Duo Admin Panel, go to **Applications → Application Catalog**.
2. Find **Admin API** and click **+ Add**.
3. On the new application's page, copy the **Integration key**, **Secret key** and **API hostname**. Treat the secret key like a password.
4. Under permissions, select only **Grant resource - Read** (to look up users and tokens) and **Grant resource - Write** (to create, attach, detach and delete tokens).
5. Optional: under **Networks for API Access**, list the IP addresses or ranges your admin workstation uses. If you leave it empty, any network can use the application.
6. Give the application a name you'll recognize, such as "YubiKey token management", and save it.

**How the scripts work:**

1. They look up the user (`GET /admin/v1/users?username=...`) and list the user's hardware tokens (`GET /admin/v1/users/[user_id]/tokens`).
2. With the serial variable empty, they stop after listing. With a serial, or `ALL`, they detach or delete the matching tokens of the chosen type.
3. Dry run is on by default: they print what they would do and change nothing. Set it to false to make the change.
4. The secret key variable is empty by default, so the script asks for the key instead of storing it in the file.

Serial values: the serial the token was imported with, for example `YK31234567-OTP` (3.5) or `YK31234567-HOTP` (4.2.3 or 4.3.3). Tokens imported with a Public ID as the serial keep it (modhex, for example `vvcccc...`).

**Python (Windows, Linux or macOS).** Install Duo's client library once with `pip install duo_client` (on Windows: `py -m pip install duo_client`). Save the script as `remove_duo_otp_token.py` in your working folder and edit the variables. Then run `python3 remove_duo_otp_token.py` from a terminal opened in that folder (on Windows: `py remove_duo_otp_token.py`).

```python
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
```

**PowerShell (Windows).** No modules needed; works in Windows PowerShell 5.1 and PowerShell 7. Save the script as `Remove-DuoOtpToken.ps1` in your working folder and edit the variables. Then run `.\Remove-DuoOtpToken.ps1` from a PowerShell window opened in that folder.

```powershell
<#
.SYNOPSIS
  List a Duo user's OTP hardware tokens (YubiKey AES / HOTP) and detach or delete one or all of them
  through the Duo Admin API. Requests are signed with Duo's v5 (HMAC-SHA512) scheme.
  Works in Windows PowerShell 5.1 and PowerShell 7. No modules required.
#>

# --- Edit these ---
$DuoIkey     = 'DIXXXXXXXXXXXXXXXXXX'           # Admin API integration key
$DuoSkey     = ''                               # Admin API secret key; leave empty to be prompted (recommended)
$DuoApiHost  = 'api-xxxxxxxx.duosecurity.com'   # Admin API hostname
$UserName    = 'jsmith'                         # Duo username (or username alias)
$TokenType   = 'yk'                             # yk = YubiKey AES (Yubico OTP), h6 = HOTP 6-digit, h8 = HOTP 8-digit
$TokenSerial = ''                               # serial to act on; '' = list only; 'ALL' = every token of $TokenType
$Action      = 'Detach'                         # Detach = remove from this user only; Delete = delete from Duo (all users)
$DryRun      = $true                            # $true = show what would happen; $false = make the change
# ------------------

if ($Action -notin 'Detach', 'Delete') { throw "Action must be 'Detach' or 'Delete'." }
if (-not $DuoSkey) {
    $secure = Read-Host 'Admin API secret key' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $DuoSkey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function ConvertTo-Hex([byte[]]$Bytes) { -join ($Bytes | ForEach-Object { $_.ToString('x2') }) }

function Invoke-DuoAdminApi {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('GET', 'DELETE')][string]$Method,
        [Parameter(Mandatory = $true)][string]$Path,
        [hashtable]$Query = @{}
    )
    # Duo v5 signing for requests without a body. The date goes in X-Duo-Date, which is also signed.
    $date = [DateTime]::UtcNow.ToString('ddd, dd MMM yyyy HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) + ' -0000'
    $keys = [string[]]@($Query.Keys)
    [Array]::Sort($keys, [StringComparer]::Ordinal)
    $qs = ($keys | ForEach-Object { [Uri]::EscapeDataString($_) + '=' + [Uri]::EscapeDataString([string]$Query[$_]) }) -join '&'
    $sha = [Security.Cryptography.SHA512]::Create()
    $bodyHash = ConvertTo-Hex $sha.ComputeHash([byte[]]@())
    $headersHash = ConvertTo-Hex $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("x-duo-date`0$date"))
    $canon = @($date, $Method.ToUpper(), $DuoApiHost.ToLower(), $Path, $qs, $bodyHash, $headersHash) -join "`n"
    $hmac = [Security.Cryptography.HMACSHA512]::new([Text.Encoding]::UTF8.GetBytes($DuoSkey))
    $sig = ConvertTo-Hex $hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($canon))
    $auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${DuoIkey}:$sig"))
    $uri = "https://$DuoApiHost$Path"
    if ($qs) { $uri += "?$qs" }
    try {
        Invoke-RestMethod -Method $Method -Uri $uri -Headers @{ 'X-Duo-Date' = $date; 'Authorization' = $auth }
    } catch {
        $detail = if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { $_.Exception.Message }
        throw "Duo API $Method $Path failed: $detail"
    }
}

$user = @((Invoke-DuoAdminApi -Method GET -Path '/admin/v1/users' -Query @{ username = $UserName }).response) | Select-Object -First 1
if (-not $user) { throw "No Duo user named '$UserName'." }

$tokens = @((Invoke-DuoAdminApi -Method GET -Path "/admin/v1/users/$($user.user_id)/tokens" -Query @{ limit = '100' }).response)
"Hardware tokens for $UserName ($($user.user_id)):"
$tokens | Format-Table type, serial, token_id -AutoSize | Out-String | Write-Output
if (-not $TokenSerial) { return }

$targets = @($tokens | Where-Object { $_.type -eq $TokenType -and ($TokenSerial -eq 'ALL' -or $_.serial -eq $TokenSerial) })
if ($targets.Count -eq 0) { throw "No $TokenType token matching '$TokenSerial' is attached to $UserName." }

foreach ($t in $targets) {
    if ($Action -eq 'Detach') {
        $what = "detach $($t.type) token $($t.serial) from $UserName"
        $path = "/admin/v1/users/$($user.user_id)/tokens/$($t.token_id)"
    } else {
        $what = "delete $($t.type) token $($t.serial) from Duo (removes it from every user)"
        $path = "/admin/v1/tokens/$($t.token_id)"
    }
    if ($DryRun) { "DRY RUN: would $what"; continue }
    $null = Invoke-DuoAdminApi -Method DELETE -Path $path
    "Done: $what"
}
```

The PowerShell script signs requests with Duo's v5 (HMAC-SHA512) method and sends the timestamp in the `X-Duo-Date` header, which is part of the signature. That header lets Windows PowerShell 5.1, which can't set a custom `Date` header, sign correctly.

After you detach or delete a token, its secrets are still on the YubiKey. Wipe the OTP slot or the OATH account before you reuse the key (6.2). Duo D100 tokens bought from Duo can't be deleted through the API, which returns error code 40007. To remove FIDO2 security keys through the API, use the passkey endpoints in 6.1.

## 7. Lifecycle and operations

Most day-to-day YubiKey work in Duo comes down to five admin actions: delete or detach credentials, issue bypass codes, change user status, resync HOTP tokens, and export inventory. The table maps common events to those actions.

| Event | What to do in Duo |
| --- | --- |
| YubiKey lost or stolen | Delete the user's passkey for that key. Delete (or detach) any OTP/HOTP tokens programmed on it. If the user needs access before a replacement arrives, issue a time-limited bypass code. Check the Authentication Log for any use since the loss. Enroll the replacement |
| User forgot the key today | Issue a single-use bypass code with a short expiry. Or move the user into a group whose policy temporarily allows another method |
| Replacement key | The user self-registers a new FIDO2 key. Program new OTP/HOTP secrets and import new tokens. Remove the old credentials |
| Key moves to another user | Passkeys can't be moved: delete it from the first user and enroll it again. For OTP/HOTP, wipe the slot or account, program new secrets and import a new token |
| HOTP codes rejected | Resync with three consecutive codes (4.4). Imported TOTP tokens can't be resynced |
| User locked out | **Users → Users** → the user → **Unlock** |
| Temporary exemption | Prefer bypass codes over Bypass status. Bypass status skips MFA and every policy restriction (it's logged) |
| Suspend a user | Set status to **Disabled**. For users synced from AD, Entra ID or Google, the source directory controls this |
| User leaves | **Users → Users** → select the user → **Actions → Remove**. The user sits in Trash (7 days by default, adjustable from 1 to 30) and can be restored. Directory-synced users can't be removed by hand. Afterward, delete or reprogram their tokens and wipe the key |

### 7.1. Bypass codes

**Admin Panel:** open the user, go to **Bypass codes**, click **Add bypass code** → **Generate Code**.

- By default a code is random, expires after 60 minutes or one use (whichever comes first), and works once.
- You can enter your own 9-digit code, change the expiry (or set **Never**), and change the number of uses (or set **Unlimited**).
- Each user can have up to 100 active codes.
- **Bypass code** must be allowed in the user's effective Authentication methods policy ([Manage Users](https://duo.com/docs/administration-users)).

**API:** `POST /admin/v1/users/[user_id]/bypass_codes`. Two defaults differ from the Admin Panel:

- `valid_secs` defaults to 0, which means the codes **never expire**. Always set it.
- The call **clears the user's existing codes** unless you pass `preserve_existing=true`.

`reuse_count` defaults to 1, and 0 means unlimited uses. One call can create at most 10 codes ([Admin API](https://duo.com/docs/adminapi)).

### 7.2. User status

The statuses are Active, Bypass, Disabled and Locked Out. Duo sets Locked Out by itself, with reasons such as failed attempts, not enrolled, Trust Monitor, or Admin API. **Unlock** restores access and keeps the user's previous status. Through the API, use `POST /admin/v1/users/[user_id]` with `status` set to `active`, `disabled`, `bypass` or `locked out`.

### 7.3. Inventory and reporting

- **Devices → Hardware Tokens → Export** gives CSV or JSON. Owners also see which admins tokens are attached to.
- **Devices → Passkeys → Export** gives CSV, JSON, PDF or a URL. Exports respect any active filters.
- To filter the Authentication Log by YubiKey factor, use `yubikey_passcode`, `hardware_token`, `WebAuthn Security Key` / `Roaming authenticator (2fa)`, `Roaming authenticator (passwordless)` and `bypass_code`. The same values work in the `factors` parameter of `GET /admin/v2/logs/authentication`.

### 7.4. Admin API setup and endpoints

Only an Owner can create the Admin API application; the full setup steps are in 6.3. In short, go to **Applications → Application Catalog**, find **Admin API**, and add it. Grant "Grant resource - Read" and "Grant resource - Write". Add "Grant administrators" only if you need to manage admins' credentials.

| Task | Endpoint | Key parameters |
| --- | --- | --- |
| List or find tokens | `GET /admin/v1/tokens` | `type` + `serial` to look up one token |
| Import a token | `POST /admin/v1/tokens` | `type` (`h6`, `h8`, `yk`), `serial`; HOTP: `secret` (hex), `counter`; YubiKey: `private_id` (12 hex), `aes_key` (32 hex) |
| Attach to a user | `POST /admin/v1/users/[user_id]/tokens` | `token_id` (each user can have up to 100) |
| Detach from a user | `DELETE /admin/v1/users/[user_id]/tokens/[token_id]` | — |
| Resync HOTP | `POST /admin/v1/tokens/[token_id]/resync` | `code1`, `code2`, `code3` |
| Delete a token | `DELETE /admin/v1/tokens/[token_id]` | D100 tokens can't be deleted |
| List a user's FIDO2 credentials | `GET /admin/v1/users/[user_id]/webauthncredentials` | — |
| Delete a FIDO2 credential | `DELETE /admin/v1/webauthncredentials/[webauthnkey]` | — |
| Create bypass codes | `POST /admin/v1/users/[user_id]/bypass_codes` | `count`, `valid_secs`, `reuse_count`, `preserve_existing` |
| Change user status | `POST /admin/v1/users/[user_id]` | `status` |

If the API is rate-limiting you, it returns HTTP 429 with error code 42901.

### 7.5. Handling OTP secrets

- Generate and convert secrets on a trusted admin workstation. Import them, then securely delete the CSV, the ykman `--config-output` file, the Yubico Authenticator export file and any notes.
- Never email seed files or store them in a ticketing system.
- Record only the token serial, the YubiKey serial and the user for inventory. Never record secrets.
- If seeds may have been exposed, treat it as a credential compromise. Reprogram the keys, delete the tokens and import new ones.
- Give users their OATH password (4.3.1) through a different channel from the key, as with a FIDO2 PIN.

### 7.6. Before the trial ends

Write down or export every custom policy and its assignments. On Duo Free, only the New User policy remains in effect, so YubiKey enforcement stops and the Admin API is no longer available.

## 8. Troubleshooting

Most failures come from one of four things: the effective policy, the secret's encoding, the HOTP counter, or a user in Bypass status. Check them in that order.

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| YubiKey passcode rejected right after import | Values swapped or mistyped, or the user touched the wrong slot (short vs long touch) | Check the private ID is 12 hex characters and the AES key is 32. If the values are lost, reprogram the slot and import again |
| No YubiKey or hardware-token option in the Universal Prompt | Token not attached to the user, or **Hardware tokens** turned off in the effective policy | Attach the token. Check which policy wins for that user and app; the Global Policy view and the Policy Calculator show settings that are overridden |
| Prompt says "You don't have an authentication option that would allow you to access this application" before it asks for a token | A Duo Directory user with no Duo password signs in to a Duo SSO application, such as Duo Central. Without a password the sign-in must be passwordless, and OTP tokens only work as a second factor | Go to **Policies → User Enrollment and Account Management**, turn on **Require password** under **Duo Directory password**, and click **Save Policy**. On the user's page, click **Edit**, then **Create temporary password**. The user signs in with it, verifies with the token and sets a new password |
| "Your account does not have access to this application" | The application's **User access** setting doesn't include the user. New applications may not let existing users authenticate | Put the user in a group (**Users → Groups**). Open the application, choose **Enable only for permitted groups** under **User access**, select the group and save |
| HOTP code rejected | Counter drift, wrong encoding (Base32 sent to Duo or hex sent to ykman), 6/8-digit mismatch, or a non-SHA-1 account | Resync. Confirm Duo got hex and the key got Base32. Make the Duo token type match `--digits`. Use SHA-1 |
| Can't add an OATH account: ykman says "YubiKey FIPS must be in FIPS approved mode prior to adding accounts", or Add account in Yubico Authenticator shows Set a password | FIPS 140-3 key (firmware 5.7) whose OATH application has no password yet | Set the OATH password (4.3.1), then add the account |
| ykman says "Unable to manage OATH over NFC without SCP" | FIPS 140-3 key on an NFC reader, and ykman found no SCP11b key to use | Program the key over USB (1.6) |
| Touch-to-type code arrives garbled | Keyboard layout (for example AZERTY digits), or a form that drops fast input | `ykman otp settings <slot> --use-numeric-keypad`, or slow output with `--pacing 20` |
| Security key option missing or enrollment fails | Roaming authenticator not allowed, unsupported browser, embedded browser without Duo Desktop, or a U2F-only key | Allow the method, use a supported browser, install Duo Desktop for thick clients, use a FIDO2 key |
| Key stops working after you turn on user verification | No PIN set, or the key was registered before UV was required | Set a PIN, then remove the key and register it again (Duo KB article 8091) |
| Passwordless not offered | Key registered as 2FA only (for example, admin-enrolled without a PIN), not a Duo SSO application, or no user verification | Re-enroll the key with a PIN (2.5), or have the user register it themselves (2.4) |
| User can't reach **Manage devices** | Self-service is off for the app, the user is in Bypass, or the portal policy doesn't allow their only method | Check **Let users remove devices, add new devices, and reactivate Duo Mobile**, the user's status, and **Policies → Self-Service Portal**. For Duo Central, check its **Self-service portal** options (2.3) |
| New policy seems to do nothing | User in Bypass status, or a higher-precedence policy overrides it | Check the user's status and the policy order (application-group, application, user-group, Global) |
| Phone passkeys get through a YubiKey-only policy | Roaming authenticator also covers cross-device (QR) passkeys | Audit `transports` and `aaguid` through the API and delete non-YubiKey credentials |
| Enforcement disappears after 30 days | The trial dropped to Duo Free, which only supports the New User policy | Subscribe to Essentials or higher and reapply the recorded policies |

## 9. References

The procedures in this guide reflect Duo's documentation as of 1 December 2026 and YubiKey Manager (ykman) 5.9.x.

### 9.1. Sources

| Source | Used for | Page date |
| --- | --- | --- |
| [Duo: Use YubiKeys with Duo](https://duo.com/docs/yubikey) | YubiKey roles, OTP slot programming, YubiKey AES import | Updated 18 Feb 2026 |
| [Duo: Manage Authentication Devices](https://duo.com/docs/administration-devices) | Token import, attach, resync and delete; passkey management | Updated 24 Nov 2026 |
| [Duo: Manage Users](https://duo.com/docs/administration-users) | Status, unlock, bypass codes, deletion and Trash | Current |
| [Duo: Policy & Control](https://duo.com/docs/policy) | Authentication methods, precedence, New User policy, editions | Current |
| [Duo: Self-Service Portal](https://duo.com/docs/self-service-portal) | Enabling self-service, portal policy, user removal of tokens | Updated 17 Apr 2026 |
| [Duo Admin API](https://duo.com/docs/adminapi) | Token, WebAuthn, bypass and user endpoints; log factor values | Updated 30 Nov 2026 |
| [Duo: Getting Started](https://duo.com/docs/getting-started) | 30-day Advantage trial and drop to Duo Free | Current |
| [Duo: Universal Prompt Update Guide](https://duo.com/docs/universal-prompt) | End of traditional prompt support | Current |
| [Duo Guide: Universal Prompt](https://guide.duo.com/universal-prompt) | Sign-in with security key, YubiKey and hardware-token passcodes; device management | Updated 8 Sep 2026 |
| [Duo Guide: Universal Prompt Enrollment](https://guide.duo.com/universal-enrollment) | Security key self-enrollment steps | Current |
| [Yubico: ykman OTP commands](https://docs.yubico.com/software/yubikey/tools/ykman/OTP_Commands.html) | `otp yubiotp`, `otp hotp`, `otp settings`, `otp delete` | Current |
| [Yubico: ykman OATH commands](https://docs.yubico.com/software/yubikey/tools/ykman/OATH_Commands.html) | `oath accounts add`, `list`, `delete`; `oath access change` | Current |
| [yubikey-manager 5.9.2 (PyPI)](https://pypi.org/project/yubikey-manager/) | Command behaviour: Base32 key parsing, `--generate`, config-output format, removed `--upload` | 5.9.2 |
