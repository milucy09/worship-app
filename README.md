# Worship Team Chords

An offline-first Flutter Android/iOS starter app specifically for church praise-and-worship teams.

## Included features

- Add, edit, delete and search worship songs
- Store lyrics and inline chords using `{G}`, `{Em7}`, `{D/F#}`, etc.
- Identify song sections with `[Intro]`, `[Verse 1]`, `[Pre-Chorus]`, `[Chorus]`, `[Bridge]`, `[Instrumental]` and `[Outro]`
- Transpose all recognized chords instantly
- Display accidentals as sharps (`#`) or flats (`b`)
- Create service lineups, reorder songs and assign the song leader and live key
- Share an individual song by QR and import it by scanning
- Attach a local MP3/M4A/AAC/WAV practice track
- MP3 play, pause, seek, speed control, whole-track loop and A–B practice loop
- Full backup/import including songs, lineups and attached audio files
- Adjustable lyrics font size, chord color and light/dark/system theme
- Dedicated standard guitar, 4-string bass and 5-string bass tuner
- Metronome
- Simple offline drum + keyboard/guitar practice accompaniment
- SQLite local storage; no sign-in required

## Project setup

This package contains the application source and bundled practice audio. Generate the standard Flutter Android/iOS host folders inside this directory:

```bash
flutter create --platforms=android,ios .
flutter pub get
```

Then add the permission entries from `platform_patches/`:

1. Copy `AndroidManifest_permissions.xml` entries below the opening `<manifest>` tag in `android/app/src/main/AndroidManifest.xml`.
2. Copy `Info.plist_permissions.xml` entries inside the main `<dict>` in `ios/Runner/Info.plist`.
3. Merge `Podfile_permission_handler.rb` into the existing iOS `post_install` block.

Run checks:

```bash
flutter clean
flutter pub get
flutter analyze
flutter test
flutter run
```

Build release files:

```bash
flutter build apk --release
flutter build appbundle --release
flutter build ios --release
```

The iOS release build requires macOS, Xcode and Apple signing.

## Song text format

```text
[Intro]
{G}  {D/F#}  {Em7}  {C}

[Verse 1]
{G}Amazing grace, how {C}sweet the sound

[Chorus]
{G}Your name is higher
{D}Your name is greater
```

Section names use square brackets. Chords use curly braces. Chord qualities and slash chords are preserved when transposed.

## Tuner note

The tuner is designed for guitar and bass, but a mobile device still needs an audio input to hear the instrument. It can use the device input or a compatible connected audio interface. The detection range, target strings and frequency stabilization are instrument-specific rather than voice-oriented.

## Practice accompaniment note

The included drum, keyboard and guitar sounds are lightweight generated practice samples. They are suitable for rehearsing timing and chord changes, but should be replaced with licensed production-quality samples before publishing a commercial app.

## QR limit

QR transfer is intended for individual songs of normal length. Very long lyric/chord sheets can exceed QR capacity; use the full `.wtbackup` backup file instead. Attached MP3/audio is included in backup files, not QR codes.
