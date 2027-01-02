<p align="center">
  <img src="docs/logo.png" width="128" alt="Oakenkey logo">
</p>

<h1 align="center">Oakenkey</h1>

<p align="center">
  Free keyboard for typing and unlimited on-device dictation on iPhone, iPad, and Android.
</p>

Oakenkey types letters, numbers, and punctuation, and it can turn speech into text on the device. Dictation is free and unlimited. There is no subscription, no account, and no paid dictation tier. Speech recognition uses Apache-2.0 TinyASR models. Core runtime files ship with the app. Language packs are free downloads from Hugging Face after you confirm the size, and they stay on the device.

<p align="center">
  <img src="docs/screenshots/iphone-dictation.png" width="220" alt="Dictating a message while holding the oak key">
  <img src="docs/screenshots/iphone-keyboard.png" width="220" alt="Oakenkey typing keyboard with its oak space key">
  <img src="docs/screenshots/iphone-clipboard.png" width="220" alt="Clipboard history in the keyboard">
</p>

## Features

- On iOS, type with a QWERTY keyboard, numbers, symbols, and emoji search
- On iOS, hold the oak key to talk and let go to finish, or tap it for a space. Slide up while holding to keep listening hands-free
- On Android, hold or tap the mic to dictate
- Say a name plus emoji, such as “smiley emoji”, to insert that emoji
- On iOS, add names and words it gets wrong to a dictionary, and close-sounding mistakes are corrected
- On iOS, autocorrect with suggestions, automatic capitals, and a double-space full stop. Delete takes a correction back
- On iOS, slide from letter to letter to type a word
- On iOS, choose how dictation is written: formal, casual, very casual, or excited
- On iOS, set how strong the haptics are, and whether clipboard history is off, dictations only, or from all apps
- On iOS, choose which microphone to use, such as the iPhone or a headset
- Choose how long clipboard history lasts, from 1 minute to 30 days
- On iOS, your text replacements from Settings work for typing and dictation
- On iOS, save your name, email, phone and address once and tap to fill them into forms
- On Android 11 or later, fill in logins and forms from your password manager above the keyboard
- Optionally clean up a transcript on the device after dictation
- Insert the transcript into the current text field
- Say "one, buy milk, two, call the bank" to get a numbered list
- Tap Paste for your latest dictation or copied text, or touch and hold it for the history
- Switch back to the system keyboard at any time
- Download only the language packs you need

On iOS, typing works without Allow Full Access and without a network connection. Dictation needs Allow Full Access, Microphone permission, and a downloaded language pack. The Android keyboard currently focuses on dictation and the mic, copy, hide, and switch controls.

## Privacy

Audio, transcripts, and typed text stay on the device. Oakenkey does not run a transcription server and does not create an account.

When a language pack is downloaded, Hugging Face receives ordinary HTTPS request metadata such as the IP address. The privacy policy describes that request:

- Privacy: https://jasonpraful.github.io/oakenkey/privacy.html
- Terms: https://jasonpraful.github.io/oakenkey/terms.html
- Support: https://jasonpraful.github.io/oakenkey/support.html

## Repository layout

- `ios/` — SwiftUI companion app and keyboard extension, generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- `android/` — Jetpack Compose companion app, `InputMethodService`, and JNI bridge
- `shared/catalog.json` — language-pack catalog
- `shared/assets/` — core runtime files (`tinyasr-relaxed.wasm` with `tinyasr.wasm` as its fallback, `silero_vad.onnx`, `tinylid.bin`, `tinypar.tpar`)
- `scripts/prepare-android-tinyasr.sh` — builds `libtinyasr.a` for Android ABIs
- `docs/` — privacy policy, terms, support, logo, screenshots, App Store notes, and the public GitHub Pages site

Language-pack model files are not stored in this repository.

## Build

### iOS

Requirements: macOS, Xcode 16 or later, XcodeGen, iOS 17 or later.

```bash
cp ios/Config/Signing.xcconfig.example ios/Config/Signing.xcconfig
# Edit ios/Config/Signing.xcconfig and set DEVELOPMENT_TEAM to your Team ID.

cd ios
xcodegen generate
open TinyASRKeyboard.xcodeproj
```

The official App Store bundle IDs are `com.jasonpraful.oakenkey` and `com.jasonpraful.oakenkey.keyboard`. A fork needs its own bundle IDs, App Group, and signing team.

To export an App Store build:

```bash
cp ios/ExportOptions-appstore.plist.example ios/ExportOptions-appstore.plist
# Edit ios/ExportOptions-appstore.plist and set teamID to your Team ID.
```

### Android

Requirements: Android Studio or a local Android SDK, NDK 27.1, CMake 3.22.1, and Rust if you need to rebuild the native TinyASR library.

```bash
cp android/local.properties.example android/local.properties
# Set sdk.dir to your Android SDK.

./scripts/prepare-android-tinyasr.sh arm64-v8a armeabi-v7a x86_64

cd android
./gradlew assembleDebug
```

`scripts/prepare-android-tinyasr.sh` clones the Apache-2.0 TinyASR sources into `third_party/`, which is gitignored.

## License

This project is licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

Third-party components keep their own licenses:

- TinyASR models and runtime: Apache-2.0
- Silero VAD: MIT
- YODAS training data: CC BY 3.0, with the attribution in NOTICE

The Apache License does not grant trademark rights. Do not use third-party product names or logos in a way that implies endorsement.

This keyboard is an independent app. It is not affiliated with, endorsed by, or an official product of Telegram. TinyASR names the speech recognition engine used here.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security reports are described in [SECURITY.md](SECURITY.md).
