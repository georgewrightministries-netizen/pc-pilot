<#
PC Pilot release builder.
Runs the same way on George's PC, on Bobby's machine, and inside
GitHub Actions on a windows-latest runner:

  1. Parse-checks PC-Pilot.ps1 (fails the build if it cannot parse)
  2. Confirms the script is ASCII-only (PowerShell 5.1 safety rule)
  3. Copies the release files into dist\PC-Pilot\
  4. Writes MANIFEST.txt with SHA256 + size for every file
  5. Zips it as PC-Pilot-v<version>.zip

Usage:  powershell -ExecutionPolicy Bypass -File .\build.ps1
#>

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$versionLine = Select-String -Path (Join-Path $root "PC-Pilot.ps1") -Pattern 'PilotVersion = "([0-9.]+)"' | Select-Object -First 1
if (-not $versionLine) { throw "Could not find PilotVersion in PC-Pilot.ps1" }
$version = $versionLine.Matches[0].Groups[1].Value
Write-Host ("Building PC Pilot v{0}" -f $version)

# 1. Parse check
$tokens = $null
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "PC-Pilot.ps1"), [ref]$tokens, [ref]$errors)
if ($errors -and $errors.Count -gt 0) {
    foreach ($e in $errors) { Write-Host ("PARSE ERROR: {0}" -f $e.Message) }
    throw "Parse check FAILED"
}
Write-Host "Parse check: OK"

# 2. ASCII check
$bytes = [System.IO.File]::ReadAllBytes((Join-Path $root "PC-Pilot.ps1"))
foreach ($b in $bytes) {
    if ($b -gt 127) { throw "PC-Pilot.ps1 is not ASCII-only" }
}
Write-Host "ASCII check: OK"

# 3-4. Stage + manifest
$stage = Join-Path (Join-Path $root "dist") "PC-Pilot"
if (Test-Path (Join-Path $root "dist")) { Remove-Item (Join-Path $root "dist") -Recurse -Force }
New-Item -ItemType Directory -Path $stage -Force | Out-Null
$releaseFiles = @("PC-Pilot.ps1", "PC-Pilot.bat", "Start-PC-Pilot.vbs", "README.md")
foreach ($f in $releaseFiles) {
    Copy-Item (Join-Path $root $f) (Join-Path $stage $f)
}
$manifest = New-Object System.Collections.ArrayList
[void]$manifest.Add(("PC Pilot v{0} - release manifest" -f $version))
[void]$manifest.Add(("Built: {0}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss")))
foreach ($f in $releaseFiles) {
    $p = Join-Path $stage $f
    $hash = (Get-FileHash $p -Algorithm SHA256).Hash
    $size = (Get-Item $p).Length
    [void]$manifest.Add(("{0}  {1} bytes  SHA256 {2}" -f $f, $size, $hash))
}
($manifest -join "`r`n") | Out-File -FilePath (Join-Path $stage "MANIFEST.txt") -Encoding ASCII

# 5. Zip
$zip = Join-Path $root ("PC-Pilot-v{0}.zip" -f $version)
Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $zip -Force
$zipHash = (Get-FileHash $zip -Algorithm SHA256).Hash
Write-Host ("Built: {0}" -f $zip)
Write-Host ("Zip SHA256: {0}" -f $zipHash)
