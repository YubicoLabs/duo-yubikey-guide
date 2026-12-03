<#
.SYNOPSIS
  Generate a random OATH-HOTP secret, add it to the connected YubiKey's OATH application
  (shown in Yubico Authenticator) and print the line to paste into Duo's hardware token import.
  The Duo serial is built from the YubiKey serial number unless you set $TokenSerial.
  The YubiKey can be connected over USB or placed on an NFC reader (set $Reader).
  Requires ykman 5.x on the PATH. Works in Windows PowerShell 5.1 and PowerShell 7.
#>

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
