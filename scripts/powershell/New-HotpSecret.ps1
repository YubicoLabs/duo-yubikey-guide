<#
.SYNOPSIS
  Generate a random 20-byte OATH-HOTP secret and print it in hex (for the Duo import)
  and Base32 (for the YubiKey). Works in Windows PowerShell 5.1 and PowerShell 7.
#>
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
