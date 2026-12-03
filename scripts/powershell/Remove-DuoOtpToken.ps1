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
