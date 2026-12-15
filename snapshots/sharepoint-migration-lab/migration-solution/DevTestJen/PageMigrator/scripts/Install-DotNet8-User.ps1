# Install .NET 8 SDK for current user only (no admin required).
# Adds %USERPROFILE%\.dotnet to your user PATH if not already present.

$InstallDir = Join-Path $env:USERPROFILE ".dotnet"
$ScriptUrl = "https://dot.net/v1/dotnet-install.ps1"
$ScriptPath = [System.IO.Path]::GetTempFileName() + ".ps1"

Write-Host "Downloading dotnet-install.ps1..."
Invoke-WebRequest -UseBasicParsing -Uri $ScriptUrl -OutFile $ScriptPath

Write-Host "Installing .NET 8 SDK to $InstallDir (current user only)..."
& $ScriptPath -Channel 8.0 -InstallDir $InstallDir

Remove-Item $ScriptPath -ErrorAction SilentlyContinue

# Ensure user PATH includes .dotnet
$currentPath = [Environment]::GetEnvironmentVariable("Path", "User")
if ($currentPath -notlike "*$InstallDir*") {
    [Environment]::SetEnvironmentVariable("Path", "$currentPath;$InstallDir", "User")
    Write-Host "Added $InstallDir to your user PATH."
} else {
    Write-Host "PATH already contains $InstallDir."
}

# Apply to current session so 'dotnet' works in this terminal immediately
$env:Path = [Environment]::GetEnvironmentVariable("Path", "User") + ";" + [Environment]::GetEnvironmentVariable("Path", "Machine")
Write-Host "Refreshed PATH in this session. If you open a new terminal later, it will see 'dotnet' automatically."
Write-Host "Done. Run: dotnet --version"
