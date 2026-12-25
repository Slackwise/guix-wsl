param(
    [string]$ImageOutput = (Join-Path (Get-Location) "guix-wsl2-x86_64.tar.gz"),
    [string]$SystemFile = (Join-Path $PSScriptRoot "system.scm"),
    [string]$ChannelsFile = (Join-Path $PSScriptRoot "channels.scm"),
    [string]$ReleaseVersion = "1.5.0"
)

$ErrorActionPreference = "Stop"
if (-not $PSBoundParameters.ContainsKey("ReleaseVersion") -and
    ($PSBoundParameters.ContainsKey("SystemFile") -or $PSBoundParameters.ContainsKey("ChannelsFile"))) {
    $ReleaseVersion = ""
}
$rootfsUrl = "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04.4/release/ubuntu-base-24.04.4-base-amd64.tar.gz"
$rootfsSha256 = "c1e67ef7b17a6300e136118bd1dc04725009cb376c1aad10abcf8cd453628d58"
$builderName = "guix-builder-$([guid]::NewGuid().ToString('N'))"
$workDir = Join-Path ([IO.Path]::GetTempPath()) $builderName
$rootfs = Join-Path $workDir "ubuntu-base.tar.gz"
$builderDir = Join-Path $workDir "distro"
$buildLog = Join-Path $workDir "build.log"
$finishedMarker = Join-Path $workDir "build.finished"
$created = $false
$transcriptStarted = $false
$revision = ""
$sourceClean = $false

if ($ReleaseVersion) {
    if ($ReleaseVersion -notmatch '^\d+\.\d+\.\d+$') {
        throw "ReleaseVersion must be an upstream Guix version such as 1.5.0."
    }
    if ($PSBoundParameters.ContainsKey("SystemFile") -or $PSBoundParameters.ContainsKey("ChannelsFile")) {
        throw "Release builds cannot use a custom system or channels file."
    }
    $SystemFile = Join-Path $PSScriptRoot "release-system.scm"
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "Git is required to record the source revision of a release build."
    }
    $revision = (& git -C $PSScriptRoot rev-parse HEAD)
    if ($LASTEXITCODE -ne 0) { throw "Could not determine source revision." }
    $changes = @(& git -C $PSScriptRoot status --porcelain)
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect source status." }
    $sourceClean = $changes.Count -eq 0
}
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL2 is required to build the image."
}
foreach ($file in @($SystemFile, $ChannelsFile)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "Input file not found: $file"
    }
}
$ImageOutput = [IO.Path]::GetFullPath($ImageOutput)
if (Test-Path -LiteralPath $ImageOutput) {
    throw "Image output already exists: $ImageOutput"
}
$manifest = "$ImageOutput.build.json"
if ($ReleaseVersion -and (Test-Path -LiteralPath $manifest)) {
    throw "Build manifest already exists: $manifest"
}
if (-not (Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($ImageOutput)) -PathType Container)) {
    throw "Image output directory must already exist."
}

function Invoke-Wsl {
    & wsl.exe @args
    if ($LASTEXITCODE -ne 0) {
        throw "WSL command failed with exit code $LASTEXITCODE."
    }
}

function ConvertTo-BuilderPath([string]$Path) {
    $result = & wsl.exe -d $builderName -u root --exec wslpath -a ([IO.Path]::GetFullPath($Path))
    if ($LASTEXITCODE -ne 0 -or -not $result) {
        throw "Could not convert path for builder: $Path"
    }
    return ($result -join "").Trim()
}

try {
    New-Item -ItemType Directory -Path $workDir | Out-Null
    Start-Transcript -Path $buildLog | Out-Null
    $transcriptStarted = $true
    Write-Host "Downloading Ubuntu Base 24.04.4 for disposable builder..."
    Invoke-WebRequest -Uri $rootfsUrl -OutFile $rootfs
    if ((Get-FileHash -LiteralPath $rootfs -Algorithm SHA256).Hash -ne $rootfsSha256) {
        throw "Ubuntu Base SHA-256 verification failed."
    }
    New-Item -ItemType Directory -Path $builderDir | Out-Null
    Invoke-Wsl --import $builderName $builderDir $rootfs --version 2
    $created = $true
    Write-Host "Preparing systemd in temporary builder $builderName..."
    Invoke-Wsl -d $builderName -u root --exec bash -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends systemd systemd-sysv dbus && printf "[boot]\nsystemd=true\n" > /etc/wsl.conf'
    Invoke-Wsl --terminate $builderName
    Invoke-Wsl -d $builderName -u root --exec bash -c 'test -d /run/systemd/system'

    $bootstrap = ConvertTo-BuilderPath (Join-Path $PSScriptRoot "bootstrap-builder.sh")
    $build = ConvertTo-BuilderPath (Join-Path $PSScriptRoot "setup-wsl.sh")
    $channels = ConvertTo-BuilderPath $ChannelsFile
    $system = ConvertTo-BuilderPath $SystemFile
    $output = ConvertTo-BuilderPath $ImageOutput
    Invoke-Wsl -d $builderName -u root --exec bash $bootstrap
    $buildArgs = @("--channels-file", $channels, "--system-file", $system, "--image-output", $output)
    if ($ReleaseVersion) {
        $buildArgs += @("--installed-guix-version", $ReleaseVersion)
    }
    Invoke-Wsl -d $builderName -u root --exec bash $build @buildArgs
    if (-not (Test-Path -LiteralPath $ImageOutput -PathType Leaf)) {
        throw "Build finished without creating $ImageOutput."
    }
    Write-Host "Built image: $ImageOutput"
    $hash = Get-FileHash -LiteralPath $ImageOutput -Algorithm SHA256
    $hash
    if ($ReleaseVersion) {
        $finalRevision = (& git -C $PSScriptRoot rev-parse HEAD)
        if ($LASTEXITCODE -ne 0) { throw "Could not recheck source revision." }
        $finalChanges = @(& git -C $PSScriptRoot status --porcelain)
        if ($LASTEXITCODE -ne 0) { throw "Could not recheck source status." }
        $sourceClean = $sourceClean -and $finalChanges.Count -eq 0 -and $revision -eq $finalRevision
        if (-not $sourceClean) {
            Write-Warning "Source was not clean and unchanged throughout the build; the image cannot be published."
        }
        $metadata = @{
            guixVersion = $ReleaseVersion
            imageFile = [IO.Path]::GetFileName($ImageOutput)
            sha256 = $hash.Hash.ToLowerInvariant()
            sourceRevision = $revision
            sourceClean = $sourceClean
        }
        [IO.File]::WriteAllText($manifest, ($metadata | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        Write-Host "Build manifest: $manifest"
    }
}
finally {
    $safeToClean = $true
    if ($created) {
        & wsl.exe --terminate $builderName
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Could not stop temporary WSL builder '$builderName'."
            $safeToClean = $false
        }
        Write-Host "Builder retained for inspection: $builderName"
    }
    if (Test-Path -LiteralPath $workDir -PathType Container) {
        Write-Host "Builder files and log: $workDir"
        if ($transcriptStarted) { Stop-Transcript | Out-Null }
        if ($safeToClean) {
            [IO.File]::WriteAllText($finishedMarker, "guix-wsl-builder-finished-v1")
        }
    }
}
