# Contributing

Thanks for helping improve TinyASR Keyboard.

## Before you start

1. Read the [README](README.md) build steps for iOS or Android.
2. Use your own Apple Team ID, bundle IDs, and App Group if you are building a fork for a device.
3. Do not commit signing files, keystores, `local.properties`, downloaded language packs, or `third_party/` build products.

## Development notes

- iOS sources live in `ios/`. After changing `ios/project.yml`, run `xcodegen generate` from `ios/`.
- Android native inference needs `./scripts/prepare-android-tinyasr.sh` before a full on-device build.
- Keep speech recognition on device. Do not add analytics, advertising, or a transcription backend without updating the privacy policy and store disclosures.
- Keyboard changes must keep typed input, a next-keyboard control, and a usable keyboard when Full Access or network access is off.

## Pull requests

- Keep changes focused.
- Describe the user-visible effect and how you tested it.
- Do not include secrets, personal data, or store credentials.
