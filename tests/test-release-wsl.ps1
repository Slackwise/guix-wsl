$ErrorActionPreference = "Stop"
$temp = Join-Path ([IO.Path]::GetTempPath()) "guix-token-test-$([guid]::NewGuid().ToString('N'))"
$mockRepo = Join-Path $temp "wsl"
$script = Join-Path $mockRepo "release-wsl.ps1"
$settings = Join-Path $mockRepo ".env"
$oldSettings = Join-Path $temp ".env"
$publisher = Join-Path $mockRepo "publish-release.ps1"
$image = Join-Path $temp "image.tar.gz"
$previousToken = $env:GH_TOKEN
$previousAccount = $env:OP_ACCOUNT
$previousGuixAccount = $env:GUIX_WSL_OP_ACCOUNT
$previousGuixVault = $env:GUIX_WSL_OP_VAULT
$global:testTokenFields = @(
    @{ type = "CONCEALED"; label = "credential"; value = "example-token" },
    @{ type = "CONCEALED"; label = "token"; value = "example-token" }
)
$global:testAccounts = @(
    @{ account_uuid = "personal-id"; email = "personal@example.test"; url = "https://personal.example.test" },
    @{ account_uuid = "work-id"; email = "work@example.test"; url = "https://work.example.test" }
)
$global:itemCalls = [Collections.Generic.List[object]]::new()
$global:publisherToken = ""
$global:testSelection = "1"
$global:testItemFails = $false

function gh { }
function Read-Host { return $global:testSelection }
function op {
    $global:LASTEXITCODE = 0
    switch ($args[0]) {
        "account" { ConvertTo-Json -InputObject $global:testAccounts -Depth 4 -Compress }
        "item" {
            $global:itemCalls.Add(@($args))
            if ($global:testItemFails) { $global:LASTEXITCODE = 1; return }
            @{ fields = $global:testTokenFields } | ConvertTo-Json -Depth 4 -Compress
        }
        default { throw "Unexpected 1Password command: $args" }
    }
}
function Assert-Fails([scriptblock]$Action, [string]$Expected) {
    try { & $Action } catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Expected failure containing: $Expected"
}
function Assert-OneItemCall([string]$Account, [string]$Vault) {
    if ($global:itemCalls.Count -ne 1) { throw "Expected exactly one 1Password item query." }
    $args = $global:itemCalls[0]
    $accountIndex = [Array]::IndexOf($args, "--account")
    $vaultIndex = [Array]::IndexOf($args, "--vault")
    if ($accountIndex -lt 0 -or $vaultIndex -lt 0 -or
        $args[$accountIndex + 1] -ne $Account -or $args[$vaultIndex + 1] -ne $Vault) {
        throw "The item query used the wrong account or vault."
    }
}
try {
    New-Item -ItemType Directory -Path $mockRepo | Out-Null
    Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) "release-wsl.ps1") -Destination $script
    @'
param([string]$ImagePath)
$global:publisherToken = $env:GH_TOKEN
if ($ImagePath -ne $global:testReleaseImage) { throw "Unexpected image path." }
'@ | Set-Content -LiteralPath $publisher
    [IO.File]::WriteAllText($image, "test image")
    [IO.File]::WriteAllText($settings, "GUIX_WSL_OP_ACCOUNT=personal@example.test`nGUIX_WSL_OP_VAULT=Private`n")
    [IO.File]::WriteAllText($oldSettings, "GUIX_WSL_OP_ACCOUNT=work-id`n")
    $global:testReleaseImage = $image
    $env:OP_ACCOUNT = "work-id"
    $env:GUIX_WSL_OP_ACCOUNT = ""
    $env:GUIX_WSL_OP_VAULT = ""
    $env:GH_TOKEN = "previous-token"

    & $script -ImagePath $image
    Assert-OneItemCall "personal-id" "Private"
    if ($global:publisherToken -ne "example-token" -or $env:GH_TOKEN -ne "previous-token") {
        throw "The publisher did not receive the selected token or restore the environment."
    }

    $global:itemCalls.Clear()
    $env:GUIX_WSL_OP_ACCOUNT = "personal-id"
    $env:GUIX_WSL_OP_VAULT = "OtherPrivate"
    & $script -ImagePath $image
    Assert-OneItemCall "personal-id" "OtherPrivate"

    $global:itemCalls.Clear()
    $env:GUIX_WSL_OP_ACCOUNT = ""
    $env:GUIX_WSL_OP_VAULT = ""
    Remove-Item -LiteralPath $settings
    & $script -ImagePath $image
    Assert-OneItemCall "personal-id" "Private"

    $global:itemCalls.Clear()
    $global:testSelection = "3"
    Assert-Fails { & $script -ImagePath $image } "Invalid 1Password account selection"
    if ($global:itemCalls.Count) { throw "Invalid selection accessed an account." }

    $global:itemCalls.Clear()
    $global:testAccounts[1].email = "personal@example.test"
    [IO.File]::WriteAllText($settings, "GUIX_WSL_OP_ACCOUNT=personal@example.test`n")
    Assert-Fails { & $script -ImagePath $image } "exactly one"
    if ($global:itemCalls.Count) { throw "Ambiguous account accessed a vault." }
    $global:testAccounts[1].email = "work@example.test"

    $global:itemCalls.Clear()
    $global:publisherToken = ""
    $global:testTokenFields[1].value = "different-token"
    Assert-Fails { & $script -ImagePath $image } "one unique"
    Assert-OneItemCall "personal-id" "Private"
    if ($global:publisherToken -or $env:GH_TOKEN -ne "previous-token") {
        throw "Ambiguous credentials reached the publisher or changed the environment."
    }

    $global:itemCalls.Clear()
    $global:testItemFails = $true
    Assert-Fails { & $script -ImagePath $image } "selected account and vault"
    Assert-OneItemCall "personal-id" "Private"
    Write-Host "Release token selection tests passed."
}
finally {
    if ($null -eq $previousToken) { Remove-Item Env:\GH_TOKEN -ErrorAction SilentlyContinue }
    else { $env:GH_TOKEN = $previousToken }
    if ($null -eq $previousAccount) { Remove-Item Env:\OP_ACCOUNT -ErrorAction SilentlyContinue }
    else { $env:OP_ACCOUNT = $previousAccount }
    if ($null -eq $previousGuixAccount) { Remove-Item Env:\GUIX_WSL_OP_ACCOUNT -ErrorAction SilentlyContinue }
    else { $env:GUIX_WSL_OP_ACCOUNT = $previousGuixAccount }
    if ($null -eq $previousGuixVault) { Remove-Item Env:\GUIX_WSL_OP_VAULT -ErrorAction SilentlyContinue }
    else { $env:GUIX_WSL_OP_VAULT = $previousGuixVault }
    foreach ($file in @($settings, $oldSettings, $publisher, $image, $script)) {
        if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
    }
    foreach ($dir in @($mockRepo, $temp)) {
        if ((Test-Path -LiteralPath $dir -PathType Container) -and
            @(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0) { Remove-Item -LiteralPath $dir }
    }
}
