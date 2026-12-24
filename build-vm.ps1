param(
    [string]$ImageOutput = (Join-Path (Get-Location) "guix-wsl2-vm.tar.gz"),
    [string]$VmImagePath = ""
)

$ErrorActionPreference = "Stop"
$rootfsUrl = "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04.4/release/ubuntu-base-24.04.4-base-amd64.tar.gz"
$rootfsSha256 = "c1e67ef7b17a6300e136118bd1dc04725009cb376c1aad10abcf8cd453628d58"
$id = [guid]::NewGuid().ToString("N")
$builderName = "guix-vm-builder-$id"
$guestName = "guix-vm-guest-$id"
$workDir = Join-Path ([IO.Path]::GetTempPath()) $builderName
$rootfs = Join-Path $workDir "ubuntu-base.tar.gz"
$bootstrap = Join-Path $workDir "vm-bootstrap.tar"
$builderDir = Join-Path $workDir "builder"
$guestDir = Join-Path $workDir "guest"
$workCreated = $false
$builderCreated = $false
$guestCreated = $false

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL2 is required to build the image."
}
$ImageOutput = [IO.Path]::GetFullPath($ImageOutput)
if (Test-Path -LiteralPath $ImageOutput) {
    throw "Image output already exists: $ImageOutput"
}
if (-not (Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($ImageOutput)) -PathType Container)) {
    throw "Image output directory must already exist."
}
if ($VmImagePath) {
    $VmImagePath = [IO.Path]::GetFullPath($VmImagePath)
    if (-not (Test-Path -LiteralPath $VmImagePath -PathType Leaf)) {
        throw "VM image not found: $VmImagePath"
    }
}
foreach ($file in @("prepare-vm.sh", "build-vm-wsl.sh", "vm-system.scm")) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) {
        throw "Builder input not found: $file"
    }
}
if (Test-Path -LiteralPath $workDir) {
    throw "Temporary builder directory already exists: $workDir"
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
    New-Item -ItemType Directory -Path $workDir -ErrorAction Stop | Out-Null
    $workCreated = $true
    Write-Host "Downloading Ubuntu Base for the temporary VM builder..."
    Invoke-WebRequest -Uri $rootfsUrl -OutFile $rootfs
    if ((Get-FileHash -LiteralPath $rootfs -Algorithm SHA256).Hash -ne $rootfsSha256) {
        throw "Ubuntu Base SHA-256 verification failed."
    }
    New-Item -ItemType Directory -Path $builderDir -ErrorAction Stop | Out-Null
    Invoke-Wsl --import $builderName $builderDir $rootfs --version 2
    $builderCreated = $true

    $prepareScript = ConvertTo-BuilderPath (Join-Path $PSScriptRoot "prepare-vm.sh")
    $guestScript = ConvertTo-BuilderPath (Join-Path $PSScriptRoot "build-vm-wsl.sh")
    $systemFile = ConvertTo-BuilderPath (Join-Path $PSScriptRoot "vm-system.scm")
    $bootstrapPath = ConvertTo-BuilderPath $bootstrap
    $outputPath = ConvertTo-BuilderPath $ImageOutput
    $vmPath = if ($VmImagePath) { ConvertTo-BuilderPath $VmImagePath } else { "-" }
    Write-Host "Verifying and preparing the official Guix 1.5.0 VM image..."
    Invoke-Wsl -d $builderName -u root --exec bash $prepareScript $vmPath $bootstrapPath
    if (-not (Test-Path -LiteralPath $bootstrap -PathType Leaf)) {
        throw "VM preparation did not produce a bootstrap archive."
    }
    New-Item -ItemType Directory -Path $guestDir -ErrorAction Stop | Out-Null
    Invoke-Wsl --import $guestName $guestDir $bootstrap --version 2
    $guestCreated = $true
    Write-Host "Building a headless WSL image using the VM's Guix store..."
    Invoke-Wsl -d $guestName -u root --exec /bin/sh $guestScript $systemFile $outputPath
    if (-not (Test-Path -LiteralPath $ImageOutput -PathType Leaf)) {
        throw "Build finished without creating $ImageOutput."
    }
    Get-FileHash -LiteralPath $ImageOutput -Algorithm SHA256
}
finally {
    if ($guestCreated) {
        & wsl.exe --unregister $guestName
        if ($LASTEXITCODE -ne 0) { Write-Warning "Could not remove temporary WSL guest '$guestName'." }
    }
    if ($builderCreated) {
        & wsl.exe --unregister $builderName
        if ($LASTEXITCODE -ne 0) { Write-Warning "Could not remove temporary WSL builder '$builderName'." }
    }
    if ($workCreated) {
        foreach ($file in @($rootfs, $bootstrap)) {
            if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
        }
        foreach ($directory in @($guestDir, $builderDir, $workDir)) {
            if ((Test-Path -LiteralPath $directory -PathType Container) -and
                @(Get-ChildItem -LiteralPath $directory -Force).Count -eq 0) {
                Remove-Item -LiteralPath $directory
            }
        }
        if (Test-Path -LiteralPath $workDir) {
            Write-Warning "Temporary builder files remain in $workDir."
        }
    }
}
