$ErrorActionPreference = "Stop"
$publish = Join-Path (Split-Path $PSScriptRoot -Parent) "publish-release.ps1"
$tempDir = Join-Path ([IO.Path]::GetTempPath()) "guix-publish-test-$([guid]::NewGuid().ToString('N'))"
$image = Join-Path $tempDir "guix-wsl2-x86_64.tar.gz"
$manifestPath = "$image.build.json"
$revision = "a" * 40
$oldRevision = "b" * 40
$installer = Join-Path (Split-Path $PSScriptRoot -Parent) "install.ps1"
$global:testMainRevision = $revision
$global:testLocalTag = $revision
$global:testTagRevision = $revision
$global:testDirty = $false
$global:testReleaseExists = $false
$global:testAnswer = ""
$global:testPrompts = 0
$global:testFailUpload = $false
$global:testCorruptBackup = $false
$global:testBadPublishedDigest = $false
$global:createdTag = ""
$global:createdRemoteTag = ""
$global:updatedRemoteTag = ""
$global:publishedArgs = @()
$global:publishedChecksum = ""
$global:publishedNotes = ""
$global:backupAssetsDir = ""
$global:remoteAssets = @()
$global:oldAssetContents = @{
    "guix-wsl2-x86_64.tar.gz" = "old image"
    "SHA256SUMS" = "old checksums"
    "install.ps1" = "old installer"
}

function Read-Host {
    param($Prompt)
    $global:testPrompts++
    return $global:testAnswer
}

function git {
    $global:LASTEXITCODE = 0
    switch ($args[2]) {
        "rev-parse" {
            if ($args[3] -eq "--quiet") {
                if ($global:testLocalTag) { $global:testLocalTag } else { $global:LASTEXITCODE = 1 }
            } elseif ($args[3] -eq "--verify") {
                $global:testLocalTag
            } else { $revision }
        }
        "status" { if ($global:testDirty) { " M system.scm" } }
        "hash-object" { $revision }
        "remote" { "https://github.com/example/guix-wsl.git" }
        "ls-remote" {
            if ($args[3] -eq "origin") { "$global:testMainRevision`trefs/heads/main" }
            elseif ($global:testTagRevision) { "$global:testTagRevision`trefs/tags/v1.5.0" }
        }
        "tag" {
            if ($args[3] -eq "--force") {
                $global:createdTag = "$($args[4])|$($args[5])"
                $global:testLocalTag = $args[5]
            } else {
                $global:createdTag = "$($args[3])|$($args[4])"
                $global:testLocalTag = $args[4]
            }
        }
        default { throw "Unexpected git command: $args" }
    }
}

function Get-TestAsset([string]$Path, [int]$Id) {
    $file = Get-Item -LiteralPath $Path
    return @{
        id = $Id
        name = $file.Name
        size = $file.Length
        state = "uploaded"
        digest = "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
    }
}

function Set-OldRelease {
    $oldDir = Join-Path $tempDir "old-assets"
    New-Item -ItemType Directory -Path $oldDir -Force | Out-Null
    $global:remoteAssets = @()
    $id = 1
    foreach ($name in $global:oldAssetContents.Keys) {
        $path = Join-Path $oldDir $name
        [IO.File]::WriteAllText($path, $global:oldAssetContents[$name])
        $global:remoteAssets += Get-TestAsset $path $id
        $id++
    }
}

function gh {
    $global:LASTEXITCODE = 0
    if ($args[0] -eq "auth") { return }
    if ($args[0] -eq "api") {
        if ($args[1] -eq "--paginate") {
            if ($global:testReleaseExists) { "v1.5.0" }
        } elseif ($args[1] -eq "--method") {
            if ($args[2] -eq "POST") { $global:createdRemoteTag = $args -join "|" }
            elseif ($args[2] -eq "PATCH") { $global:updatedRemoteTag = $args -join "|" }
            else { throw "Unexpected API method: $args" }
            $global:testTagRevision = $revision
        } elseif ($args[1] -eq "repos/example/guix-wsl/releases/tags/v1.5.0") {
            @{
                id = 100
                tag_name = "v1.5.0"
                updated_at = "2026-01-01T00:00:00Z"
                assets = @($global:remoteAssets)
            } | ConvertTo-Json -Depth 10 -Compress
        } else { throw "Unexpected API command: $args" }
        return
    }
    if ($args[0] -ne "release") { throw "Unexpected gh command: $args" }
    switch ($args[1]) {
        "download" {
            $index = [Array]::IndexOf($args, "--dir")
            $global:backupAssetsDir = $args[$index + 1]
            foreach ($name in $global:oldAssetContents.Keys) {
                $content = $global:oldAssetContents[$name]
                if ($global:testCorruptBackup -and $name -eq "install.ps1") { $content = "bad installer" }
                [IO.File]::WriteAllText((Join-Path $global:backupAssetsDir $name), $content)
            }
        }
        "create" {
            $global:publishedArgs = @($args)
            $global:publishedChecksum = Get-Content -LiteralPath $args[4] -Raw
            $notesIndex = [Array]::IndexOf($args, "--notes-file")
            $global:publishedNotes = Get-Content -LiteralPath $args[$notesIndex + 1] -Raw
            $global:remoteAssets = @(
                (Get-TestAsset $args[3] 11),
                (Get-TestAsset $args[4] 12),
                (Get-TestAsset $args[5] 13)
            )
            $global:testReleaseExists = $true
        }
        "upload" {
            if (-not (Test-Path -LiteralPath (Join-Path $global:backupAssetsDir "install.ps1"))) {
                throw "Existing release was not backed up before upload."
            }
            $global:publishedArgs = @($args)
            $global:publishedChecksum = Get-Content -LiteralPath $args[4] -Raw
            if ($global:testFailUpload) { $global:LASTEXITCODE = 1; return }
            $global:remoteAssets = @(
                (Get-TestAsset $args[3] 11),
                (Get-TestAsset $args[4] 12),
                (Get-TestAsset $args[5] 13)
            )
            if ($global:testBadPublishedDigest) { $global:remoteAssets[0].digest = "sha256:$('0' * 64)" }
        }
        "edit" {
            $notesIndex = [Array]::IndexOf($args, "--notes-file")
            $global:publishedNotes = Get-Content -LiteralPath $args[$notesIndex + 1] -Raw
        }
        default { throw "Unexpected release command: $args" }
    }
}

function Assert-Fails([scriptblock]$Action, [string]$Expected) {
    try { & $Action } catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Expected failure containing: $Expected"
}

function Remove-TestBackup {
    if (-not $global:backupAssetsDir) { return }
    foreach ($name in $global:oldAssetContents.Keys) {
        $path = Join-Path $global:backupAssetsDir $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path }
    }
    $root = Split-Path $global:backupAssetsDir -Parent
    $snapshot = Join-Path $root "release.json"
    if (Test-Path -LiteralPath $snapshot -PathType Leaf) { Remove-Item -LiteralPath $snapshot }
    foreach ($dir in @($global:backupAssetsDir, $root)) {
        if ((Test-Path -LiteralPath $dir -PathType Container) -and
            @(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0) { Remove-Item -LiteralPath $dir }
    }
    $global:backupAssetsDir = ""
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
    if ($global:testPrompts -ne 0 -or $global:publishedArgs[1] -ne "create" -or
        $global:publishedArgs[2] -ne "v1.5.0" -or
        $global:publishedArgs -notcontains "example/guix-wsl" -or
        $global:publishedArgs -notcontains "--verify-tag" -or
        [IO.Path]::GetFileName($global:publishedArgs[5]) -ne "install.ps1" -or
        $global:publishedChecksum -ne "$hash  guix-wsl2-x86_64.tar.gz`n" -or
        $global:publishedNotes -notlike "*guest*") {
        throw "New release arguments, notes, or checksum were incorrect."
    }

    $global:testReleaseExists = $false
    $global:testTagRevision = ""
    $global:testLocalTag = ""
    & $publish -ImagePath $image
    if ($global:createdTag -ne "v1.5.0|$revision" -or
        $global:createdRemoteTag -notlike "*ref=refs/tags/v1.5.0*" -or
        $global:createdRemoteTag -notlike "*sha=$revision*") {
        throw "Missing local and remote release tags were not created."
    }

    $global:testReleaseExists = $false
    $global:testLocalTag = $oldRevision
    Assert-Fails { & $publish -ImagePath $image } "Local tag"
    $global:testLocalTag = $revision
    $global:testTagRevision = $oldRevision
    Assert-Fails { & $publish -ImagePath $image } "Remote tag"
    $global:testTagRevision = $revision
    $global:testMainRevision = $oldRevision
    Assert-Fails { & $publish -ImagePath $image } "origin/main"
    $global:testMainRevision = $revision

    Set-OldRelease
    $global:testReleaseExists = $true
    $global:testAnswer = "cancel"
    $global:publishedArgs = @()
    & $publish -ImagePath $image
    if ($global:testPrompts -ne 1 -or $global:publishedArgs.Count -ne 0 -or $global:backupAssetsDir) {
        throw "Cancelling an existing release performed work."
    }

    $global:testAnswer = "RE-RELEASE"
    $global:testLocalTag = $oldRevision
    $global:testTagRevision = $oldRevision
    & $publish -ImagePath $image
    if ($global:testPrompts -ne 2 -or $global:publishedArgs[1] -ne "upload" -or
        $global:publishedArgs -notcontains "--clobber" -or
        $global:updatedRemoteTag -notlike "*PATCH*force=true*" -or
        $global:createdTag -ne "v1.5.0|$revision" -or
        $global:publishedNotes -notlike "*guest*" -or
        (Test-Path -LiteralPath (Split-Path $global:backupAssetsDir -Parent))) {
        throw "Confirmed replacement did not update and verify the release."
    }

    Set-OldRelease
    $global:testLocalTag = $oldRevision
    $global:testTagRevision = $oldRevision
    $global:testFailUpload = $true
    $global:backupAssetsDir = ""
    Assert-Fails { & $publish -ImagePath $image } "asset replacement failed"
    if (-not (Test-Path -LiteralPath (Join-Path $global:backupAssetsDir "install.ps1")) -or
        -not (Test-Path -LiteralPath (Join-Path (Split-Path $global:backupAssetsDir -Parent) "release.json"))) {
        throw "A failed replacement did not retain its recovery backup."
    }
    Remove-TestBackup

    Set-OldRelease
    $global:testFailUpload = $false
    $global:testCorruptBackup = $true
    $global:testLocalTag = $oldRevision
    $global:testTagRevision = $oldRevision
    $global:updatedRemoteTag = ""
    Assert-Fails { & $publish -ImagePath $image } "backup checksum mismatch"
    if ($global:updatedRemoteTag) { throw "A bad backup changed the remote tag." }
    Remove-TestBackup

    Set-OldRelease
    $global:testCorruptBackup = $false
    $global:testBadPublishedDigest = $true
    $global:testLocalTag = $oldRevision
    $global:testTagRevision = $oldRevision
    Assert-Fails { & $publish -ImagePath $image } "asset failed verification"
    if (-not (Test-Path -LiteralPath (Join-Path $global:backupAssetsDir "install.ps1"))) {
        throw "An unverified release did not retain its recovery backup."
    }
    Remove-TestBackup

    $global:testBadPublishedDigest = $false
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
    Write-Host "Release publisher tests passed."
}
finally {
    Remove-TestBackup
    foreach ($name in $global:oldAssetContents.Keys) {
        $path = Join-Path (Join-Path $tempDir "old-assets") $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path }
    }
    foreach ($file in @($manifestPath, $image)) {
        if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
    }
    foreach ($dir in @((Join-Path $tempDir "old-assets"), $tempDir)) {
        if ((Test-Path -LiteralPath $dir -PathType Container) -and
            @(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0) { Remove-Item -LiteralPath $dir }
    }
}
