$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
if ($IsWindows) {
    # Select the newest numbered release branch, never the master build.
    # CI dependency only: never bundled or downloaded by the application.
    $zip = Join-Path $env:RUNNER_TEMP 'ffmpeg-stable.zip'
    $directory = Join-Path $env:RUNNER_TEMP 'livephoto-ffmpeg-stable'
    # Download the build publisher's checksum manifest directly; the REST
    # metadata endpoint can return 404 on the Windows runner.
    $baseUrl = 'https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/latest'
    $manifest = Join-Path $env:RUNNER_TEMP 'ffmpeg-checksums.sha256'
    Invoke-WebRequest "$baseUrl/checksums.sha256" -OutFile $manifest
    $assets = foreach ($line in Get-Content -LiteralPath $manifest) {
        if ($line -cmatch '^([0-9a-f]{64})\s+\*?(ffmpeg-n(\d+\.\d+(?:\.\d+)?)-latest-win64-gpl-\3\.zip)$') {
            [pscustomobject]@{ Hash = $Matches[1]; Name = $Matches[2]; Version = [version]$Matches[3] }
        }
    }
    $asset = $assets | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $asset -or @($assets | Where-Object Version -eq $asset.Version).Count -ne 1) {
        throw 'Missing or ambiguous Windows stable FFmpeg archive in the checksum manifest.'
    }
    Invoke-WebRequest "$baseUrl/$($asset.Name)" -OutFile $zip
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $asset.Hash) {
        throw 'FFmpeg archive SHA-256 mismatch.'
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $directory
    $binaries = @(Get-ChildItem $directory -Recurse -File -Filter ffmpeg.exe)
    if ($binaries.Count -ne 1) { throw 'Missing or ambiguous FFmpeg executable.' }
    $ffmpeg = $binaries[0].FullName
} else {
    if ($IsLinux) {
        $brew = '/home/linuxbrew/.linuxbrew/bin/brew'
    } else { $brew = (Get-Command brew -ErrorAction Stop).Source }
    & $brew update
    if ($LASTEXITCODE -ne 0) { throw 'Homebrew update failed.' }
    & $brew list --versions ffmpeg
    if ($LASTEXITCODE -eq 0) { & $brew upgrade ffmpeg } else { & $brew install ffmpeg }
    if ($LASTEXITCODE -ne 0) { throw 'Stable FFmpeg provisioning failed.' }
    $prefix = & $brew --prefix ffmpeg
    if ($LASTEXITCODE -ne 0) { throw 'Missing FFmpeg formula prefix.' }
    $ffmpeg = Join-Path $prefix 'bin/ffmpeg'
}
& $ffmpeg -version | Set-Content ci-output/native-ffmpeg-version.txt
if ($LASTEXITCODE -ne 0) { throw 'FFmpeg version check failed.' }
$encoders = (& $ffmpeg -hide_banner -encoders 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or $encoders -notmatch 'libx264' -or $encoders -notmatch 'libx265' -or $encoders -notmatch '\baac\b') { throw 'Required fixture encoders unavailable.' }
"LIVEPHOTO_FFMPEG=$ffmpeg" | Add-Content $env:GITHUB_ENV
Write-Host 'Stable external FFmpeg available for mandatory Native validation.'
