# Builds the Windows installer and Android APK, then uploads them with their update feeds to the LAN server.
# Installed apps see the new version on their next update check. Bump the versions in
# native/desktop/package.json and native/android/AndroidManifest.xml (versionCode too) first.
param(
  # Windows server: files go over SSH to $Staging, then into the WSL folder nginx serves.
  [string]$Server = 'Admin@192.168.0.130',
  [string]$Key = "$env:USERPROFILE\.ssh\tt-winserver",
  [string]$Staging = 'C:/tt-install/publish',
  [string]$Distro = 'Ubuntu-24.04',
  [string]$RemoteDir = '/opt/tool-tracker/lan-certificates/downloads',
  [switch]$SkipWindows,
  [switch]$SkipAndroid
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$out = Join-Path $repo 'outputs\native'
$upload = @()

if (-not $SkipWindows) {
  Push-Location (Join-Path $PSScriptRoot 'desktop')
  try {
    npm test; if ($LASTEXITCODE) { throw 'Desktop tests failed' }
    npm run dist:win; if ($LASTEXITCODE) { throw 'Windows build failed' }
    $version = (Get-Content package.json -Raw | ConvertFrom-Json).version
  } finally { Pop-Location }
  $exe = Get-Item (Join-Path $out "desktop\Mould-Tracker-$version-win-x64.exe")
  $feed = [ordered]@{ version = $version; file = $exe.Name; sha256 = (Get-FileHash $exe.FullName -Algorithm SHA256).Hash.ToLower() }
  $feedFile = Join-Path $out 'windows-latest.json'
  [IO.File]::WriteAllText($feedFile, ($feed | ConvertTo-Json) + "`n")
  # Upload the installer before its feed so clients never see a feed pointing at a missing file.
  $upload += $exe.FullName, $feedFile
}

if (-not $SkipAndroid) {
  python (Join-Path $PSScriptRoot 'android\build.py'); if ($LASTEXITCODE) { throw 'Android build failed' }
  $feedFile = Join-Path $out 'android-latest.json'
  $apk = Join-Path $out ((Get-Content $feedFile -Raw | ConvertFrom-Json).file)
  $upload += $apk, $feedFile
}

ssh -i $Key -o IdentitiesOnly=yes -o BatchMode=yes $Server "New-Item -ItemType Directory -Force '$Staging' | Out-Null"
if ($LASTEXITCODE) { throw 'Could not create the staging folder' }
foreach ($file in $upload) {
  Write-Host "Uploading $(Split-Path $file -Leaf)"
  scp -i $Key -o IdentitiesOnly=yes -o BatchMode=yes $file "${Server}:$Staging/"
  if ($LASTEXITCODE) { throw "Upload failed: $file" }
}
# Move installers/APKs before their feeds so clients never see a feed pointing at a missing file.
$wslStaging = '/mnt/' + $Staging.Substring(0,1).ToLower() + $Staging.Substring(2)
$script = @"
set -e
mkdir -p '$RemoteDir'
cd '$wslStaging'
for f in *.apk *.exe *.json; do if [ -e "`$f" ]; then install -m 644 "`$f" '$RemoteDir/'; fi; done
rm -f '$wslStaging'/*
cd '$RemoteDir'
sha256sum *.apk *.exe 2>/dev/null > SHA256SUMS.txt || true
ls -l
"@
$scriptFile = Join-Path $env:TEMP 'tt-publish.sh'
[IO.File]::WriteAllText($scriptFile, $script.Replace("`r`n", "`n"))
scp -i $Key -o IdentitiesOnly=yes -o BatchMode=yes $scriptFile "${Server}:$Staging/../tt-publish.sh"
if ($LASTEXITCODE) { throw 'Upload failed: publish script' }
$wslScript = (Split-Path $wslStaging -Parent).Replace('\','/') + '/tt-publish.sh'
ssh -i $Key -o IdentitiesOnly=yes -o BatchMode=yes $Server "wsl.exe -d $Distro -u root -- bash $wslScript; `$c=`$LASTEXITCODE; Remove-Item '$Staging/../tt-publish.sh' -EA 0; exit `$c"
if ($LASTEXITCODE) { throw 'Publishing on the server failed' }
Write-Host 'Published. Installed apps will offer the update on their next check.'
