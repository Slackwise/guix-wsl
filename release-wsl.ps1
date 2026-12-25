param(
    [Parameter(Mandatory = $true)]
    [string]$ImagePath
)

$ErrorActionPreference = "Stop"
if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) {
    throw "Image not found: $ImagePath. Build it first."
}
foreach ($command in @("op", "gh")) {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "$command is required to publish the release."
    }
}
$itemName = "Guix WSL2 Release API Token"
$settings = @{}
$settingsFile = Join-Path $PSScriptRoot ".env"
if (Test-Path -LiteralPath $settingsFile) {
    if (-not (Test-Path -LiteralPath $settingsFile -PathType Leaf)) {
        throw "Publishing settings path is not a file: $settingsFile"
    }
    foreach ($line in Get-Content -LiteralPath $settingsFile) {
        if ($line -match '^\s*(#|$)') { continue }
        if ($line -notmatch '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$') {
            throw "Invalid entry in publishing settings: $settingsFile"
        }
        $key = $Matches[1]
        $value = $Matches[2]
        if ($key -in @("GUIX_WSL_OP_ACCOUNT", "GUIX_WSL_OP_VAULT")) {
            if ($settings.ContainsKey($key)) { throw "Duplicate $key in $settingsFile" }
            if ($value.Length -ge 2 -and
                (($value.StartsWith('"') -and $value.EndsWith('"')) -or
                 ($value.StartsWith("'") -and $value.EndsWith("'")))) {
                $value = $value.Substring(1, $value.Length - 2)
            }
            if (-not $value.Trim()) { throw "Empty $key in $settingsFile" }
            $settings[$key] = $value
        }
    }
}
$account = if ($env:GUIX_WSL_OP_ACCOUNT) { $env:GUIX_WSL_OP_ACCOUNT } else { $settings.GUIX_WSL_OP_ACCOUNT }
$vault = if ($env:GUIX_WSL_OP_VAULT) { $env:GUIX_WSL_OP_VAULT } elseif ($settings.GUIX_WSL_OP_VAULT) {
    $settings.GUIX_WSL_OP_VAULT
} else { "Private" }
$accountsJson = & op account list --format=json
if ($LASTEXITCODE -ne 0) { throw "Could not list 1Password accounts." }
$accounts = @($accountsJson | ConvertFrom-Json | Where-Object { $_.account_uuid })
if ($account) {
    $matchingAccounts = @($accounts | Where-Object {
        $_.account_uuid -eq $account -or $_.email -eq $account -or
        ($_.url -and $_.url.TrimEnd('/') -eq $account.TrimEnd('/'))
    })
    if ($matchingAccounts.Count -ne 1) {
        throw "The configured account does not match exactly one 1Password account. Use its account UUID."
    }
    $selectedAccount = $matchingAccounts[0]
} elseif ($accounts.Count -eq 1) {
    $selectedAccount = $accounts[0]
} elseif ($accounts.Count -gt 1) {
    Write-Host "Select the 1Password account containing the release token:"
    for ($i = 0; $i -lt $accounts.Count; $i++) {
        Write-Host "  $($i + 1). $($accounts[$i].email) ($($accounts[$i].url))"
    }
    [int]$selection = 0
    $answer = Read-Host "Account number"
    if (-not [int]::TryParse($answer, [ref]$selection) -or $selection -lt 1 -or $selection -gt $accounts.Count) {
        throw "Invalid 1Password account selection."
    }
    $selectedAccount = $accounts[$selection - 1]
} else {
    throw "No configured 1Password accounts were found."
}
$itemJson = & op item get $itemName --account $selectedAccount.account_uuid --vault $vault --format=json
if ($LASTEXITCODE -ne 0) { throw "Could not read the release token from the selected account and vault." }
$item = $itemJson | Out-String | ConvertFrom-Json
$tokens = @($item.fields |
    Where-Object { $_.type -eq "CONCEALED" -and $_.label -in @("credential", "token") -and $_.value } |
    ForEach-Object { $_.value } | Select-Object -Unique)
if ($tokens.Count -ne 1) {
    throw "The 1Password item must contain one unique concealed credential or token value."
}
$previousToken = $env:GH_TOKEN
try {
    $env:GH_TOKEN = $tokens[0]
    & (Join-Path $PSScriptRoot "publish-release.ps1") -ImagePath $ImagePath
}
finally {
    if ($null -eq $previousToken) { Remove-Item Env:\GH_TOKEN -ErrorAction SilentlyContinue }
    else { $env:GH_TOKEN = $previousToken }
    $tokens = $null
    $item = $null
    $itemJson = $null
}
