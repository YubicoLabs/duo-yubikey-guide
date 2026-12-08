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
