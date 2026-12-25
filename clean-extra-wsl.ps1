param(
    [string]$WorkspaceRoot = (Get-Location).Path,
    [string]$ExtraDirectory = "",
    [string]$ExtraImageName = ""
)

$ErrorActionPreference = "Stop"
$workspace = [IO.Path]::GetFullPath($WorkspaceRoot)
if ($ExtraImageName -and
    ([IO.Path]::GetFileName($ExtraImageName) -ne $ExtraImageName -or
     $ExtraImageName -in @(".", ".."))) {
    throw "ExtraImageName must be a file name, not a path."
}
$additionalImages = @(
    (Join-Path $workspace "guix-wsl2-x86_64.tar.gz"),
    (Join-Path $env:TEMP "guix-wsl2-production-stock.tar.gz"),
    (Join-Path $env:TEMP "guix-wsl2-production-personal.tar.gz"),
    (Join-Path $env:TEMP "guix-wsl2-production-custom.tar.gz")
)
if ($ExtraDirectory) {
    $additionalImages += Join-Path $ExtraDirectory "guix-wsl2-x86_64.tar.gz"
}
if ($ExtraImageName) {
    foreach ($directory in @($env:TEMP, $workspace, $PSScriptRoot, $ExtraDirectory)) {
        if ($directory) { $additionalImages += Join-Path $directory $ExtraImageName }
    }
}
& (Join-Path $PSScriptRoot "clean-wsl.ps1") -AdditionalImagePaths $additionalImages
