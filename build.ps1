param(
    [string]$ImageOutput = (Join-Path (Get-Location) "guix-wsl2.tar.gz"),
    [string]$SystemFile = (Join-Path $PSScriptRoot "system.scm"),
    [string]$ChannelsFile = (Join-Path $PSScriptRoot "channels.scm")
)

$ErrorActionPreference = "Stop"
$rootfsUrl = "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04.4/release/ubuntu-base-24.04.4-base-amd64.tar.gz"
$rootfsSha256 = "c1e67ef7b17a6300e136118bd1dc04725009cb376c1aad10abcf8cd453628d58"
$builderName = "guix-builder-$([guid]::NewGuid().ToString('N'))"
$workDir = Join-Path ([IO.Path]::GetTempPath()) $builderName
$rootfs = Join-Path $workDir "ubuntu-base.tar.gz"
$builderDir = Join-Path $workDir "distro"
$created = $false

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
    Invoke-Wsl -d $builderName -u root --exec bash $build --channels-file $channels --system-file $system --image-output $output
    if (-not (Test-Path -LiteralPath $ImageOutput -PathType Leaf)) {
        throw "Build finished without creating $ImageOutput."
    }
    Write-Host "Built image: $ImageOutput"
    Get-FileHash -LiteralPath $ImageOutput -Algorithm SHA256
}
finally {
    if ($created) {
        & wsl.exe --unregister $builderName
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Could not remove temporary WSL builder '$builderName'; remove it manually."
        }
    }
    if (Test-Path -LiteralPath $rootfs -PathType Leaf) {
        Remove-Item -LiteralPath $rootfs
    }
    if ((Test-Path -LiteralPath $builderDir -PathType Container) -and
        @(Get-ChildItem -LiteralPath $builderDir -Force).Count -eq 0) {
        Remove-Item -LiteralPath $builderDir
    }
    if ((Test-Path -LiteralPath $workDir -PathType Container) -and
        @(Get-ChildItem -LiteralPath $workDir -Force).Count -eq 0) {
        Remove-Item -LiteralPath $workDir
    }
    if (Test-Path -LiteralPath $workDir) {
        Write-Warning "Temporary builder files remain in $workDir."
    }
}
