<#
.SYNOPSIS
  Convert a Base32 OATH secret (as used by ykman and Yubico Authenticator) to the hex form
  the Duo hardware token import expects. Works in Windows PowerShell 5.1 and PowerShell 7.
#>

# --- Edit these ---
$Base32Secret = 'PASTE_BASE32_SECRET_HERE'   # for example, the secret ykman --generate printed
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
