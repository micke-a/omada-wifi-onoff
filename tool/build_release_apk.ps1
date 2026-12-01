<#
.SYNOPSIS
  Builds the release APK (or Google Play app bundle) and copies it to Google Drive.

.DESCRIPTION
  1. Reads the version and build number from pubspec.yaml.
  2. Makes sure Gradle runs on JDK 17/21 (Gradle 8.14 does not run on JDK 25): if the
     active JDK is newer than 21, it picks a JDK 21/17 from SDKMAN or Android Studio's
     JBR for this build only.
  3. Runs `flutter build apk --release` (or `flutter build appbundle --release`).
  4. Copies the result to <Destination>, overwriting any existing file:
       APK:    omada-wifi-<version>.apk
       Bundle: omada-wifi-<version>-b<buildNumber>.aab

  Signing comes from android/key.properties (see android/key.properties.example).
  Without it, APKs are signed with the debug key (warning) and bundles are refused,
  because Google Play rejects debug-signed uploads.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tool\build_release_apk.ps1

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tool\build_release_apk.ps1 -Bundle

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tool\build_release_apk.ps1 -Destination "D:\apks"
#>
param(
  [string]$Destination = 'G:\My Drive\Misc',
  [switch]$Bundle,
  [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

function Get-JavaMajor([string]$javaExe) {
  if (-not (Test-Path $javaExe)) { return $null }
  $out = & cmd /c "`"$javaExe`" -version 2>&1"
  if ("$out" -match 'version "(\d+)') { return [int]$Matches[1] }
  return $null
}

function Select-Jdk {
  $current = if ($env:JAVA_HOME) { Join-Path $env:JAVA_HOME 'bin\java.exe' } else { (Get-Command java -ErrorAction SilentlyContinue).Source }
  $major = if ($current) { Get-JavaMajor $current } else { $null }
  if ($major -and $major -ge 17 -and $major -le 21) { Write-Output "JDK: $major (current)"; return }

  $candidates = @()
  $sdkman = Join-Path $HOME '.sdkman\candidates\java'
  if (Test-Path $sdkman) {
    $candidates += Get-ChildItem $sdkman -Directory | Where-Object { $_.Name -match '^(21|17)\.' } |
      Sort-Object Name -Descending | ForEach-Object { $_.FullName }
  }
  $candidates += @("$env:ProgramFiles\Android\Android Studio\jbr", "$env:LOCALAPPDATA\Programs\Android Studio\jbr")

  foreach ($home_ in $candidates) {
    $m = Get-JavaMajor (Join-Path $home_ 'bin\java.exe')
    if ($m -and $m -ge 17 -and $m -le 21) {
      $env:JAVA_HOME = $home_
      $env:Path = "$home_\bin;$env:Path"
      Write-Output "JDK: $m ($home_)"
      return
    }
  }
  throw "No JDK 17/21 found (current is $major). Install one, or set JAVA_HOME to a JDK 17/21."
}

$fullVersion = (Select-String -Path pubspec.yaml -Pattern '^version:\s+(\S+)').Matches[0].Groups[1].Value
$version = $fullVersion -replace '\+.*', ''
$buildNumber = if ($fullVersion -match '\+(\d+)$') { $Matches[1] } else { '1' }
Write-Output "Version: $version (build $buildNumber)"

if (Test-Path 'android\key.properties') {
  Write-Output 'Signing: release key (android\key.properties)'
} elseif ($Bundle) {
  throw 'android\key.properties not found. Google Play needs bundles signed with your release key - see android\key.properties.example.'
} else {
  Write-Warning 'android\key.properties not found: signing with the DEBUG key (only updates installs built on this PC).'
}

if ($Bundle) {
  $artifact = 'build\app\outputs\bundle\release\app-release.aab'
  $name = "omada-wifi-$version-b$buildNumber.aab"
  $buildArgs = @('build', 'appbundle', '--release')
} else {
  $artifact = 'build\app\outputs\flutter-apk\app-release.apk'
  $name = "omada-wifi-$version.apk"
  $buildArgs = @('build', 'apk', '--release')
}

if (-not $SkipBuild) {
  Select-Jdk
  flutter @buildArgs
  if ($LASTEXITCODE -ne 0) { throw "flutter $($buildArgs -join ' ') failed (exit $LASTEXITCODE)" }
}
if (-not (Test-Path $artifact)) { throw "Build output not found: $artifact" }

if (-not (Test-Path $Destination)) { throw "Destination folder not found: $Destination (is Google Drive running?)" }
$target = Join-Path $Destination $name
Copy-Item -Path $artifact -Destination $target -Force

$sizeMb = [math]::Round((Get-Item $target).Length / 1MB, 1)
Write-Output "Copied to: $target ($sizeMb MB)"
