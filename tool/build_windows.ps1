<#
.SYNOPSIS
Builds the CrispOffice desktop app for Windows.

.DESCRIPTION
MSVC fails when the checkout is in a long path, so this builds through a
temporary drive letter. It runs at low priority with a limited number of jobs,
which keeps a small computer usable.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 -Jobs 2
#>
param(
  # Compiler processes at the same time.
  [ValidateRange(1, 64)][int]$Jobs = 4,
  # Adds the optional spelling backend. Needs Python and downloads its source.
  [switch]$Hunspell,
  [string]$Python = 'python',
  # Directory with flutter.bat, if it is not on PATH.
  [string]$FlutterBin
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = 'packages\quds_office_editor\example'
$release = Join-Path $root "$app\build\windows\x64\runner\Release"

function Invoke-Tool([string]$File, [string[]]$Arguments) {
  & $File @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$File failed with exit code $LASTEXITCODE." }
}

$running = Get-Process CrispOffice -ErrorAction SilentlyContinue |
  Where-Object { $_.Path -and $_.Path.StartsWith($release, 'OrdinalIgnoreCase') }
if ($running) { throw 'Close CrispOffice first. Its files are replaced by the build.' }

if ($FlutterBin) { $env:PATH = "$FlutterBin;$env:PATH" }
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw 'flutter is not on PATH. Set -FlutterBin.'
}
if ($Hunspell -and -not (Get-Command cmake -ErrorAction SilentlyContinue)) {
  # Visual Studio contains CMake but does not add it to PATH.
  $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
  $cmake = & $vswhere -latest -products * -find '**\CMake\bin\cmake.exe' | Select-Object -First 1
  if (-not $cmake) { throw 'CMake was not found.' }
  $env:PATH = "$(Split-Path -Parent $cmake);$env:PATH"
}

$drive = [char[]]'OPQRSTUVWXYZ' | ForEach-Object { "${_}:" } |
  Where-Object { -not (Test-Path "$_\") } | Select-Object -First 1
if (-not $drive) { throw 'No drive letter is free.' }

# Child processes inherit this priority.
$self = Get-Process -Id $PID
$priority = $self.PriorityClass
$parallel = $env:CMAKE_BUILD_PARALLEL_LEVEL
$self.PriorityClass = 'BelowNormal'
$env:CMAKE_BUILD_PARALLEL_LEVEL = $Jobs
Invoke-Tool subst @($drive, $root)
Push-Location
try {
  Set-Location "$drive\$app"
  # CMake and Flutter store absolute paths, so a build from another path is
  # unusable. The output of the last build stays until the new one replaces it.
  $cache = 'build\windows\x64\CMakeCache.txt'
  $source = "CMAKE_HOME_DIRECTORY:INTERNAL=$drive/$($app.Replace('\', '/'))/windows"
  if ((Test-Path $cache) -and -not (Select-String -Path $cache -SimpleMatch $source -Quiet)) {
    Write-Host 'Removing the caches of a build from another path.'
    foreach ($stale in 'build\windows', '.dart_tool\flutter_build', 'windows\flutter\ephemeral') {
      if (Test-Path $stale) { Remove-Item $stale -Recurse -Force }
    }
  }
  Invoke-Tool flutter @('build', 'windows', '--release')
  if ($Hunspell) {
    Set-Location "$drive\"
    $target = "$($app.Replace('\', '/'))/build/windows/x64/runner/Release"
    Invoke-Tool $Python @(
      'packages/quds_proofing_hunspell/tool/build.py', '--native',
      '--output', 'build/hunspell-windows',
      '--install-native', $target,
      '--install-licenses', "$target/hunspell-licenses")
  }
} finally {
  Pop-Location
  subst $drive /D
  $env:CMAKE_BUILD_PARALLEL_LEVEL = $parallel
  $self.PriorityClass = $priority
}
Write-Host "Built $release\CrispOffice.exe"
