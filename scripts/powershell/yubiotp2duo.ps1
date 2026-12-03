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
