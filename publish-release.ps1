param(
    [Parameter(Mandatory = $true)]
    [string]$ImagePath
)

$ErrorActionPreference = "Stop"
$ImagePath = [IO.Path]::GetFullPath($ImagePath)
$manifestPath = "$ImagePath.build.json"
$installer = Join-Path $PSScriptRoot "install.ps1"
if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) {
    throw "Image not found: $ImagePath"
}
if ([IO.Path]::GetFileName($ImagePath) -ne "guix-wsl2-x86_64.tar.gz") {
    throw "Release image must be named guix-wsl2-x86_64.tar.gz."
}
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "Build manifest not found: $manifestPath"
}
if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) {
    throw "Installer not found: $installer"
}
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
if ($manifest.guixVersion -notmatch '^\d+\.\d+\.\d+$' -or
    $manifest.imageFile -ne [IO.Path]::GetFileName($ImagePath) -or
    $manifest.sha256 -notmatch '^[0-9a-fA-F]{64}$' -or
    $manifest.sourceRevision -notmatch '^[0-9a-f]{40,64}$' -or
    $manifest.sourceClean -isnot [bool] -or -not $manifest.sourceClean) {
    throw "Invalid release build manifest, or the source was not clean when the image was built."
}
$hash = (Get-FileHash -LiteralPath $ImagePath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($hash -ne $manifest.sha256) {
    throw "Image does not match the build manifest."
}
foreach ($command in @("git", "gh")) {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "$command is required to publish a release."
    }
}
$revision = & git -C $PSScriptRoot rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw "Could not determine source revision." }
if ($revision -ne $manifest.sourceRevision) { throw "Source revision differs from the release build." }
$changes = @(& git -C $PSScriptRoot status --porcelain)
if ($LASTEXITCODE -ne 0) { throw "Could not inspect source status." }
if ($changes.Count -ne 0) { throw "Source repository must be clean before publishing." }
$origin = & git -C $PSScriptRoot remote get-url origin
if ($LASTEXITCODE -ne 0) { throw "Could not inspect the origin remote." }
if ($origin -notmatch '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)(?<repo>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$') {
    throw "Origin must be a GitHub repository."
}
$repo = $Matches.repo
$tag = "v$($manifest.guixVersion)"
$escapedTag = [regex]::Escape($tag)

function Get-RemoteTag {
    $refs = @(& git -C $PSScriptRoot ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}")
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect the remote release tag." }
    $plain = @($refs | Where-Object { $_ -match "`trefs/tags/$escapedTag$" })
    $peeled = @($refs | Where-Object { $_ -match "`trefs/tags/$escapedTag\^\{\}$" })
    if ($plain.Count -gt 1 -or $peeled.Count -gt 1 -or ($peeled.Count -and -not $plain.Count)) {
        throw "Unexpected remote release tag references."
    }
    $object = if ($plain.Count) { ($plain[0] -split '\s+')[0] } else { "" }
    $commit = if ($peeled.Count) { ($peeled[0] -split '\s+')[0] } else { $object }
    return [pscustomobject]@{ Object = $object; Commit = $commit }
}

function Get-Release {
    $json = & gh api "repos/$repo/releases/tags/$tag"
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect release $tag." }
    $release = $json | Out-String | ConvertFrom-Json
    if (-not $release.id -or $release.tag_name -cne $tag) {
        throw "GitHub returned an unexpected release for $tag."
    }
    return $release
}

$mainRef = @(& git -C $PSScriptRoot ls-remote origin "refs/heads/main")
if ($LASTEXITCODE -ne 0) { throw "Could not inspect origin/main." }
if ($mainRef.Count -ne 1 -or ($mainRef[0] -split '\s+')[0] -ne $revision) {
    throw "Push the release build's source revision to origin/main before publishing."
}
$localTag = @(& git -C $PSScriptRoot rev-parse --quiet --verify "refs/tags/$tag^{commit}")
$localTagExists = $LASTEXITCODE -eq 0
if (-not $localTagExists -and $LASTEXITCODE -ne 1) { throw "Could not inspect local tag $tag." }
if ($localTagExists -and $localTag.Count -ne 1) { throw "Unexpected local tag $tag." }
$localTagObject = ""
if ($localTagExists) {
    $localTagObject = & git -C $PSScriptRoot rev-parse --verify "refs/tags/$tag"
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect local tag object $tag." }
}
$remoteTag = Get-RemoteTag

& gh auth status --hostname github.com
if ($LASTEXITCODE -ne 0) { throw "GitHub CLI authentication failed." }
$releaseTags = @(& gh api --paginate "repos/$repo/releases?per_page=100" --jq '.[].tag_name')
if ($LASTEXITCODE -ne 0) { throw "Could not list GitHub releases." }
$replace = $releaseTags -ccontains $tag
if ($replace) {
    Write-Host "Release $tag already exists. Releasing again replaces its assets and moves the version tag to $revision."
    if ((Read-Host "Type RE-RELEASE to continue, or anything else to cancel") -cne "RE-RELEASE") {
        Write-Host "Release cancelled."
        return
    }
} else {
    if ($localTagExists -and $localTag[0] -ne $revision) {
        throw "Local tag $tag does not point to the release build's source revision."
    }
    if ($remoteTag.Commit -and $remoteTag.Commit -ne $revision) {
        throw "Remote tag $tag does not point to the release build's source revision."
    }
}

$tempDir = Join-Path ([IO.Path]::GetTempPath()) "guix-release-$([guid]::NewGuid().ToString('N'))"
$checksum = Join-Path $tempDir "SHA256SUMS"
$releaseInstaller = Join-Path $tempDir "install.ps1"
$notesFile = Join-Path $tempDir "release-notes.txt"
$backupDir = ""
$backupAssets = @()
$mutationStarted = $false
$completed = $false
try {
    New-Item -ItemType Directory -Path $tempDir | Out-Null
    [IO.File]::WriteAllText($checksum, "$hash  guix-wsl2-x86_64.tar.gz`n", [Text.Encoding]::ASCII)
    Copy-Item -LiteralPath $installer -Destination $releaseInstaller
    $trackedInstaller = & git -C $PSScriptRoot rev-parse "${revision}:install.ps1"
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect the committed installer." }
    $installerBlob = & git -C $PSScriptRoot hash-object --no-filters $releaseInstaller
    if ($LASTEXITCODE -ne 0 -or $installerBlob -ne $trackedInstaller) {
        throw "Installer does not match the release source revision."
    }
    $notes = @'
Guix System {VERSION} for WSL2, built from commit {REVISION}.

The image starts as the upstream `guest` account, initially with an empty password.
Run `passwd` after login. Common administrative tools are included.

## Install

Install WSL2 and download all three release assets into the same directory.
From PowerShell:

```powershell
$expected = ((Get-Content .\SHA256SUMS) -split '\s+')[0]
if ((Get-FileHash .\guix-wsl2-x86_64.tar.gz -Algorithm SHA256).Hash -ne $expected) {
    throw "Image checksum mismatch"
}
.\install.ps1 -ImagePath .\guix-wsl2-x86_64.tar.gz
```

The checksum detects corruption, not authenticity. The installer does not
overwrite an existing distribution.

## Configure

Edit `/etc/config.scm` to declare system changes, then run:

```sh
sudo guix system reconfigure --no-bootloader --no-kexec /etc/config.scm
```

Use `sudo guix-wsl-system roll-back` or
`sudo guix-wsl-system switch-generation NUMBER` for generation changes, then
restart the distribution with `wsl.exe --terminate Guix` in PowerShell,
substituting its name if necessary. Keep the WSL boot command in `/etc/wsl.conf`.
'@
    $notes = $notes.Replace("{VERSION}", $manifest.guixVersion).Replace("{REVISION}", $revision)
    [IO.File]::WriteAllText($notesFile, $notes, [Text.UTF8Encoding]::new($false))
    $expectedAssets = @(
        @{ path = $ImagePath; size = (Get-Item -LiteralPath $ImagePath).Length; hash = $hash },
        @{ path = $checksum; size = (Get-Item -LiteralPath $checksum).Length
           hash = (Get-FileHash -LiteralPath $checksum -Algorithm SHA256).Hash.ToLowerInvariant() },
        @{ path = $releaseInstaller; size = (Get-Item -LiteralPath $releaseInstaller).Length
           hash = (Get-FileHash -LiteralPath $releaseInstaller -Algorithm SHA256).Hash.ToLowerInvariant() }
    )

    if ($replace) {
        $release = Get-Release
        $backupAssets = @($release.assets | Where-Object { $_ })
        $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($asset in $backupAssets) {
            $name = [string]$asset.name
            if (-not $name -or $name -in @(".", "..") -or
                [IO.Path]::GetFileName($name) -cne $name -or
                $name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
                -not $names.Add($name)) {
                throw "Release contains an asset name that cannot be safely backed up: $name"
            }
        }
        $backupDir = Join-Path ([IO.Path]::GetTempPath()) "guix-release-backup-$([guid]::NewGuid().ToString('N'))"
        $assetsDir = Join-Path $backupDir "assets"
        New-Item -ItemType Directory -Path $assetsDir -Force | Out-Null
        $snapshot = @{
            localTagObject = $localTagObject
            remoteTagObject = $remoteTag.Object
            release = $release
        }
        [IO.File]::WriteAllText((Join-Path $backupDir "release.json"),
            ($snapshot | ConvertTo-Json -Depth 40), [Text.UTF8Encoding]::new($false))
        Write-Host "Backing up the existing release to $backupDir"
        if ($backupAssets.Count) {
            & gh release download $tag --repo $repo --dir $assetsDir
            if ($LASTEXITCODE -ne 0) { throw "Could not back up existing release assets." }
        }
        foreach ($asset in $backupAssets) {
            $path = Join-Path $assetsDir $asset.name
            if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or
                (Get-Item -LiteralPath $path).Length -ne $asset.size) {
                throw "Release asset backup is missing or incomplete: $($asset.name)"
            }
            if ($asset.digest -and
                $asset.digest -ne "sha256:$((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant())") {
                throw "Release asset backup checksum mismatch: $($asset.name)"
            }
        }
        $currentRelease = Get-Release
        $oldAssets = @($backupAssets | Sort-Object id | ForEach-Object { "$($_.id):$($_.name):$($_.size):$($_.digest)" })
        $currentAssets = @($currentRelease.assets | Where-Object { $_ } | Sort-Object id |
            ForEach-Object { "$($_.id):$($_.name):$($_.size):$($_.digest)" })
        if ($currentRelease.id -ne $release.id -or $currentRelease.updated_at -ne $release.updated_at -or
            ($oldAssets -join "`n") -cne ($currentAssets -join "`n") -or
            (Get-RemoteTag).Object -cne $remoteTag.Object) {
            throw "Release or remote tag changed during backup; retry after reviewing it."
        }
    }

    $currentHead = & git -C $PSScriptRoot rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $currentHead -ne $revision) { throw "Source revision changed before publishing." }
    $currentChanges = @(& git -C $PSScriptRoot status --porcelain)
    if ($LASTEXITCODE -ne 0 -or $currentChanges.Count) { throw "Source changed before publishing." }
    $currentMain = @(& git -C $PSScriptRoot ls-remote origin "refs/heads/main")
    if ($LASTEXITCODE -ne 0 -or $currentMain.Count -ne 1 -or
        ($currentMain[0] -split '\s+')[0] -ne $revision) {
        throw "origin/main changed before publishing."
    }
    $currentLocalTag = @(& git -C $PSScriptRoot rev-parse --quiet --verify "refs/tags/$tag")
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 1) { throw "Could not recheck local tag $tag." }
    if (($currentLocalTag -join "") -cne $localTagObject -or
        (Get-RemoteTag).Object -cne $remoteTag.Object) {
        throw "A release tag changed before publishing."
    }
    if ((Get-FileHash -LiteralPath $ImagePath -Algorithm SHA256).Hash -ne $hash) {
        throw "Image changed before publishing."
    }

    $mutationStarted = $true
    if (-not $remoteTag.Object) {
        & gh api --method POST "repos/$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$revision" --silent
        if ($LASTEXITCODE -ne 0) { throw "Could not create remote tag $tag." }
    } elseif ($remoteTag.Commit -ne $revision) {
        & gh api --method PATCH "repos/$repo/git/refs/tags/$tag" -f "sha=$revision" -F "force=true" --silent
        if ($LASTEXITCODE -ne 0) { throw "Could not update remote tag $tag." }
    }
    if (-not $localTagExists) {
        & git -C $PSScriptRoot tag $tag $revision
        if ($LASTEXITCODE -ne 0) { throw "Could not create local tag $tag." }
    } elseif ($localTag[0] -ne $revision) {
        & git -C $PSScriptRoot tag --force $tag $revision
        if ($LASTEXITCODE -ne 0) { throw "Could not update local tag $tag." }
    }

    if ($replace) {
        & gh release upload $tag $ImagePath $checksum $releaseInstaller --repo $repo --clobber
        if ($LASTEXITCODE -ne 0) { throw "GitHub release asset replacement failed." }
        & gh release edit $tag --repo $repo --title "Guix System $($manifest.guixVersion) for WSL2" --notes-file $notesFile
        if ($LASTEXITCODE -ne 0) { throw "GitHub release notes update failed." }
    } else {
        & gh release create $tag $ImagePath $checksum $releaseInstaller --repo $repo --verify-tag `
            --title "Guix System $($manifest.guixVersion) for WSL2" --notes-file $notesFile
        if ($LASTEXITCODE -ne 0) { throw "GitHub release creation failed." }
    }
    $published = Get-Release
    foreach ($expected in $expectedAssets) {
        $name = [IO.Path]::GetFileName($expected.path)
        $assets = @($published.assets | Where-Object { $_.name -ceq $name })
        if ($assets.Count -ne 1 -or $assets[0].state -ne "uploaded" -or
            $assets[0].size -ne $expected.size -or
            $assets[0].digest -ne "sha256:$($expected.hash)") {
            throw "Published release asset failed verification: $name"
        }
    }
    if ((Get-RemoteTag).Commit -ne $revision) { throw "Published tag does not match the build revision." }
    $publishedLocalTag = @(& git -C $PSScriptRoot rev-parse --quiet --verify "refs/tags/$tag^{commit}")
    if ($LASTEXITCODE -ne 0 -or $publishedLocalTag.Count -ne 1 -or $publishedLocalTag[0] -ne $revision) {
        throw "Local tag does not match the build revision."
    }
    $completed = $true
    Write-Host "Published and verified $tag."
}
finally {
    if ($backupDir -and -not $completed) {
        $detail = if ($mutationStarted) { "The release may be partially updated." } else { "The release was not changed." }
        Write-Warning "$detail Backup and original tag information are retained at $backupDir"
    }
    foreach ($file in @($checksum, $releaseInstaller, $notesFile)) {
        if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
    }
    if ((Test-Path -LiteralPath $tempDir -PathType Container) -and
        @(Get-ChildItem -LiteralPath $tempDir -Force).Count -eq 0) {
        Remove-Item -LiteralPath $tempDir
    }
    if ($backupDir) {
        if ($completed) {
            foreach ($asset in $backupAssets) {
                $path = Join-Path $backupDir "assets\$($asset.name)"
                if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path }
            }
            $snapshotPath = Join-Path $backupDir "release.json"
            if (Test-Path -LiteralPath $snapshotPath -PathType Leaf) { Remove-Item -LiteralPath $snapshotPath }
            $assetsDir = Join-Path $backupDir "assets"
            foreach ($dir in @($assetsDir, $backupDir)) {
                if ((Test-Path -LiteralPath $dir -PathType Container) -and
                    @(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0) { Remove-Item -LiteralPath $dir }
            }
            if (Test-Path -LiteralPath $backupDir) { Write-Warning "Release backup could not be fully removed: $backupDir" }
        }
    }
}
