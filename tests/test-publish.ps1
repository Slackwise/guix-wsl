$ErrorActionPreference = "Stop"
$publish = Join-Path (Split-Path $PSScriptRoot -Parent) "publish-release.ps1"
$tempDir = Join-Path ([IO.Path]::GetTempPath()) "guix-publish-test-$([guid]::NewGuid().ToString('N'))"
$image = Join-Path $tempDir "guix-wsl2-x86_64.tar.gz"
$manifestPath = "$image.build.json"
$revision = "a" * 40
$global:testTagRevision = $revision
$global:testMissingTag = $false
$global:testDirty = $false
$global:publishedArgs = @()
$global:publishedChecksum = ""

function git {
    $global:LASTEXITCODE = 0
    switch ($args[2]) {
        "rev-parse" { $revision }
        "status" { if ($global:testDirty) { " M system.scm" } }
        "remote" { "https://github.com/example/guix-wsl2.git" }
        "ls-remote" { if (-not $global:testMissingTag) { "$global:testTagRevision`trefs/tags/v1.5.0" } }
        default { throw "Unexpected git command: $args" }
    }
}

function gh {
    $global:LASTEXITCODE = 0
    if ($args[0] -eq "auth") { return }
    if ($args[0] -ne "release" -or $args[1] -ne "create") {
        throw "Unexpected gh command: $args"
    }
    $global:publishedArgs = @($args)
    $global:publishedChecksum = Get-Content -LiteralPath $args[4] -Raw
}

function Assert-Fails([scriptblock]$Action, [string]$Expected) {
    try {
        & $Action
    } catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Expected failure containing: $Expected"
}

try {
    New-Item -ItemType Directory -Path $tempDir | Out-Null
    [IO.File]::WriteAllText($image, "test image")
    $hash = (Get-FileHash -LiteralPath $image -Algorithm SHA256).Hash.ToLowerInvariant()
    $metadata = @{
        guixVersion = "1.5.0"
        imageFile = [IO.Path]::GetFileName($image)
        sha256 = $hash
        sourceRevision = $revision
        sourceClean = $true
    }
    $metadata | ConvertTo-Json | Set-Content -LiteralPath $manifestPath

    & $publish -ImagePath $image
    if ($global:publishedArgs[2] -ne "v1.5.0" -or
        $global:publishedArgs -notcontains "example/guix-wsl2" -or
        $global:publishedArgs -notcontains "--verify-tag" -or
        $global:publishedChecksum -ne "$hash  guix-wsl2-x86_64.tar.gz`n") {
        throw "Release arguments or checksum were incorrect."
    }

    $global:publishedArgs = @()
    $global:testMissingTag = $true
    Assert-Fails { & $publish -ImagePath $image } "Push tag"
    $global:testMissingTag = $false
    $global:testTagRevision = "b" * 40
    Assert-Fails { & $publish -ImagePath $image } "does not point"
    $global:testTagRevision = $revision
    $global:testDirty = $true
    Assert-Fails { & $publish -ImagePath $image } "must be clean"
    $global:testDirty = $false
    $metadata.sourceClean = $false
    $metadata | ConvertTo-Json | Set-Content -LiteralPath $manifestPath
    Assert-Fails { & $publish -ImagePath $image } "source was not clean"
    $metadata.sourceClean = $true
    $metadata | ConvertTo-Json | Set-Content -LiteralPath $manifestPath
    [IO.File]::WriteAllText($image, "modified image")
    Assert-Fails { & $publish -ImagePath $image } "does not match"
    if ($global:publishedArgs.Count -ne 0) { throw "Invalid release was published." }
    Write-Host "Release publisher tests passed."
}
finally {
    if (Test-Path -LiteralPath $manifestPath) { Remove-Item -LiteralPath $manifestPath }
    if (Test-Path -LiteralPath $image) { Remove-Item -LiteralPath $image }
    if (Test-Path -LiteralPath $tempDir) { Remove-Item -LiteralPath $tempDir }
}
