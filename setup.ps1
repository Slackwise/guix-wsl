param(
    [string]$Distro = "Ubuntu",
    [string]$ChannelsFile,
    [string]$ManifestFile
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL is not available. Install WSL2 and a Linux distribution first."
}

$setupScript = Join-Path $PSScriptRoot "setup-wsl.sh"
if (-not (Test-Path $setupScript)) {
    throw "Could not find Guix WSL setup script: $setupScript"
}

function ConvertTo-WslPath([string]$WindowsPath) {
    $resolved = [IO.Path]::GetFullPath($WindowsPath)
    $converted = (& wsl.exe -d $Distro --exec wslpath -a $resolved).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw "Could not convert path '$WindowsPath' for WSL."
    }
    return $converted
}

$wslSetupScript = ConvertTo-WslPath $setupScript

Write-Host "Configuring WSL systemd for '$Distro'..."
& wsl.exe -d $Distro -u root --exec bash $wslSetupScript --configure-only
if ($LASTEXITCODE -ne 0) {
    throw "Failed to configure WSL systemd."
}

Write-Host "Restarting WSL..."
& wsl.exe --shutdown
if ($LASTEXITCODE -ne 0) {
    throw "Failed to restart WSL."
}

$arguments = @()
if ($ChannelsFile) {
    $arguments += "--channels-file"
    $arguments += ConvertTo-WslPath $ChannelsFile
}
if ($ManifestFile) {
    $arguments += "--manifest-file"
    $arguments += ConvertTo-WslPath $ManifestFile
}

Write-Host "Installing and configuring Guix..."
& wsl.exe -d $Distro --exec bash $wslSetupScript @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Guix WSL setup failed."
}

Write-Host "Guix setup is complete in WSL distribution '$Distro'."
