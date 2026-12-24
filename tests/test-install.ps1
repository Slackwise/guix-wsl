$ErrorActionPreference = "Stop"
$installScript = Join-Path (Split-Path $PSScriptRoot -Parent) "install.ps1"
$temp = Join-Path ([IO.Path]::GetTempPath()) "guix-install-test-$([guid]::NewGuid().ToString('N'))"
$image = Join-Path $temp "image.tar.gz"
$install = Join-Path $temp "distro"
$global:installCalls = [Collections.Generic.List[string]]::new()
$global:existingDistributions = @("Ubuntu")
$global:importExitCode = 0

function wsl.exe {
    $global:installCalls.Add(($args -join "|"))
    $global:LASTEXITCODE = 0
    switch ($args[0]) {
        "--list" { $global:existingDistributions }
        "--import" { $global:LASTEXITCODE = $global:importExitCode }
        "-d" { }
        default { throw "Unexpected WSL command: $args" }
    }
}
function Assert-Fails([scriptblock]$Action, [string]$Expected) {
    try { & $Action } catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Expected failure containing: $Expected"
}

try {
    New-Item -ItemType Directory -Path $temp | Out-Null
    [IO.File]::WriteAllText($image, "test image")
    & $installScript -ImagePath $image -InstallPath $install
    if ($global:installCalls.Count -ne 3 -or
        $global:installCalls[1] -ne "--import|Guix|$install|$image|--version|2" -or
        $global:installCalls[2] -ne "-d|Guix") {
        throw "Expected image import and interactive startup."
    }
    Remove-Item -LiteralPath $install
    $global:installCalls.Clear()
    $global:existingDistributions = @("G`0u`0i`0x`0")
    Assert-Fails { & $installScript -ImagePath $image -InstallPath $install } "distribution already exists"
    if ($global:installCalls.Count -ne 1 -or (Test-Path -LiteralPath $install)) {
        throw "Existing distribution was not preserved."
    }
    $global:existingDistributions = @("Ubuntu")
    $global:installCalls.Clear()
    New-Item -ItemType Directory -Path $install | Out-Null
    Assert-Fails { & $installScript -ImagePath $image -InstallPath $install } "Install path already exists"
    if ($global:installCalls.Count -ne 0) { throw "Existing install path was not preserved." }
    Remove-Item -LiteralPath $install
    $global:importExitCode = 1
    Assert-Fails { & $installScript -ImagePath $image -InstallPath $install } "WSL import failed"
    if ($global:installCalls.Count -ne 2 -or -not (Test-Path -LiteralPath $install)) {
        throw "Failed import was not retained for inspection."
    }
    Write-Host "WSL install tests passed."
}
finally {
    if (Test-Path -LiteralPath $install) { Remove-Item -LiteralPath $install }
    if (Test-Path -LiteralPath $image) { Remove-Item -LiteralPath $image }
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
}
