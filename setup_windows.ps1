$ErrorActionPreference = 'Stop'

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw 'Flutter was not found in PATH. Install Flutter and restart PowerShell.'
}

Write-Host 'Generating Android and iOS host projects...'
flutter create --platforms=android,ios .

$manifest = 'android/app/src/main/AndroidManifest.xml'
if (Test-Path $manifest) {
  $text = Get-Content $manifest -Raw
  if ($text -notmatch 'android.permission.RECORD_AUDIO') {
    $permissions = @"
    <uses-permission android:name="android.permission.RECORD_AUDIO" />
    <uses-permission android:name="android.permission.CAMERA" />
"@
    $text = $text -replace '(<manifest[^>]*>)', "`$1`r`n$permissions"
    Set-Content $manifest $text -Encoding UTF8
  }
}

$plist = 'ios/Runner/Info.plist'
if (Test-Path $plist) {
  $text = Get-Content $plist -Raw
  if ($text -notmatch 'NSMicrophoneUsageDescription') {
    $keys = @"
    <key>NSMicrophoneUsageDescription</key>
    <string>Worship Team Chords uses audio input to tune a guitar or bass.</string>
    <key>NSCameraUsageDescription</key>
    <string>Worship Team Chords uses the camera to scan song QR codes.</string>
"@
    $text = $text -replace '</dict>', "$keys`r`n</dict>"
    Set-Content $plist $text -Encoding UTF8
  }
}

$podfile = 'ios/Podfile'
if (Test-Path $podfile) {
  $text = Get-Content $podfile -Raw
  if ($text -notmatch 'PERMISSION_MICROPHONE=1') {
    $needle = 'flutter_additional_ios_build_settings(target)'
    $replacement = @"
flutter_additional_ios_build_settings(target)
    target.build_configurations.each do |config|
      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= [
        '`$(inherited)',
        'PERMISSION_MICROPHONE=1',
        'PERMISSION_CAMERA=1',
      ]
    end
"@
    $text = $text.Replace($needle, $replacement)
    Set-Content $podfile $text -Encoding UTF8
  }
}

Write-Host 'Installing packages...'
flutter pub get

Write-Host 'Running analyzer...'
flutter analyze

Write-Host 'Setup complete. Run: flutter run'
