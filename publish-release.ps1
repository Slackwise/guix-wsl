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
$mainRef = @(& git -C $PSScriptRoot ls-remote origin "refs/heads/main")
if ($LASTEXITCODE -ne 0) { throw "Could not inspect origin/main." }
if ($mainRef.Count -ne 1 -or ($mainRef[0] -split '\s+')[0] -ne $revision) {
    throw "Push the release build's source revision to origin/main before publishing."
}
$localTag = @(& git -C $PSScriptRoot rev-parse --quiet --verify "refs/tags/$tag^{commit}")
$localTagExists = $LASTEXITCODE -eq 0
if ($localTagExists -and ($localTag.Count -ne 1 -or $localTag[0] -ne $revision)) {
    throw "Local tag $tag does not point to the release build's source revision."
}
$refs = @(& git -C $PSScriptRoot ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}")
if ($LASTEXITCODE -ne 0) { throw "Could not inspect the remote release tag." }
$tagRef = $refs | Where-Object { $_ -match "`trefs/tags/$escapedTag$" } | Select-Object -First 1
$peeledRef = $refs | Where-Object { $_ -match "`trefs/tags/$escapedTag\^\{\}$" } | Select-Object -First 1
if ($peeledRef) { $tagRef = $peeledRef }
if ($tagRef -and ($tagRef -split '\s+')[0] -ne $revision) {
    throw "Remote tag $tag does not point to the release build's source revision."
}
& gh auth status --hostname github.com
if ($LASTEXITCODE -ne 0) { throw "GitHub CLI authentication failed." }
if (-not $tagRef) {
    & gh api --method POST "repos/$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$revision" --silent
    if ($LASTEXITCODE -ne 0) { throw "Could not create remote tag $tag." }
}
if (-not $localTagExists) {
    & git -C $PSScriptRoot tag $tag $revision
    if ($LASTEXITCODE -ne 0) { throw "Could not create local tag $tag." }
}

$tempDir = Join-Path ([IO.Path]::GetTempPath()) "guix-release-$([guid]::NewGuid().ToString('N'))"
$checksum = Join-Path $tempDir "SHA256SUMS"
try {
    New-Item -ItemType Directory -Path $tempDir | Out-Null
    [IO.File]::WriteAllText($checksum, "$hash  guix-wsl2-x86_64.tar.gz`n", [Text.Encoding]::ASCII)
    & gh release create $tag $ImagePath $checksum $installer --repo $repo --verify-tag `
        --title "Guix System $($manifest.guixVersion) for WSL2" `
        --notes "Guix System $($manifest.guixVersion) for WSL2."
    if ($LASTEXITCODE -ne 0) { throw "GitHub release creation failed." }
}
finally {
    if (Test-Path -LiteralPath $checksum -PathType Leaf) { Remove-Item -LiteralPath $checksum }
    if (Test-Path -LiteralPath $tempDir -PathType Container) { Remove-Item -LiteralPath $tempDir }
}
