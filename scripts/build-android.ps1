param(
    [string]$FlutterCommand = 'flutter',
    [string]$BuildName = '',
    [string]$BuildNumber = ''
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not (Test-Path (Join-Path $root 'android\key.properties'))) {
    throw 'android/key.properties not found. Create the release keystore and key.properties before building a release APK.'
}

$flutter = $FlutterCommand
if (-not (Get-Command $flutter -ErrorAction SilentlyContinue)) {
    if ($env:FLUTTER_ROOT) {
        $candidate = Join-Path $env:FLUTTER_ROOT 'bin\flutter.bat'
        if (Test-Path $candidate) {
            $flutter = $candidate
        }
    }
    if ($flutter -eq $FlutterCommand) {
        throw 'Flutter CLI not found. Add flutter to PATH or set FLUTTER_ROOT.'
    }
}

function Invoke-Flutter {
    param([string[]]$Arguments)
    & $flutter @Arguments 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) {
            Write-Host $_.Exception.Message
        } else {
            Write-Host ([string]$_)
        }
    }
    return $LASTEXITCODE
}

$exitCode = Invoke-Flutter -Arguments @('pub', 'get')
if ($exitCode -ne 0) { throw 'flutter pub get failed' }

$buildArgs = @('build', 'apk', '--release', '--split-per-abi')
if ($BuildName) { $buildArgs += "--build-name=$BuildName" }
if ($BuildNumber) { $buildArgs += "--build-number=$BuildNumber" }

$exitCode = Invoke-Flutter -Arguments $buildArgs
if ($exitCode -ne 0) { throw 'flutter build apk failed' }

$version = (Select-String -Path (Join-Path $root 'pubspec.yaml') -Pattern '^version:\s*([^\s+]+)' | Select-Object -First 1).Matches[0].Groups[1].Value
$outputDirectory = Join-Path $root 'artifacts\android'
New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null

$abis = @('arm64-v8a', 'armeabi-v7a', 'x86_64')
foreach ($abi in $abis) {
    $apk = Join-Path $root "build\app\outputs\flutter-apk\app-$abi-release.apk"
    if (-not (Test-Path $apk)) {
        throw "Expected APK not found at $apk"
    }
    $outputApk = Join-Path $outputDirectory "offline2fa-android-$version-$abi.apk"
    Copy-Item $apk $outputApk -Force
    $size = [math]::Round((Get-Item $outputApk).Length / 1MB, 2)
    $hash = (Get-FileHash $outputApk -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Output "APK [$abi]: $outputApk ($size MB)"
    Write-Output "SHA256 [$abi]: $hash"
}
