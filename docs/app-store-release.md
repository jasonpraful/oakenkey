# TinyASR App Store release prep

This is the working checklist for a first iOS App Store submission. Android Play listing can follow the same product copy.

## Product

- Name: TinyASR
- Subtitle: On-device voice keyboard
- Bundle ID: `com.jasonpraful.tinyasr`
- Keyboard extension: `com.jasonpraful.tinyasr.keyboard`
- Version: 1.0.0 (2)
- Category: Productivity
- Price: free, no in-app purchases

## Short description

Type or dictate into any app. Speech uses on-device TinyASR models. Hold the mic, insert the transcript, then jump back to the system keyboard.

## Description

TinyASR is a keyboard for typing and on-device dictation.

- Type letters, numbers, and punctuation
- Hold or tap the mic to dictate
- Insert the transcript into the current text field
- Copy the last result if you want it on the clipboard
- Tap the keyboard button to move to the next keyboard
- Tap the hide button to dismiss the keyboard

Speech recognition uses Apache-2.0 TinyASR models. Core runtime files ship with the app. Language packs download on demand from Hugging Face after you confirm the size, and they stay on the device.

TinyASR does not create an account and does not send audio to a transcription server.

Typing works without Allow Full Access and without a network connection. Dictation needs Allow Full Access, Microphone permission, and a downloaded language pack.

The developer does not accept responsibility for TinyASR. The installer requires agreement to the terms, including the no-liability and indemnity statement.

## Keywords

dictation,speech,keyboard,offline,voice,transcribe,on-device,typing

## Privacy nutrition labels

Select **Data Not Collected**.

Audio and typed text are processed on device. Language pack downloads are HTTPS file fetches to Hugging Face and do not include dictation or keystrokes. The privacy policy discloses that Hugging Face receives ordinary download request metadata such as IP address.

Privacy policy: https://jasonpraful.github.io/tinyasr/privacy.html
Support: https://jasonpraful.github.io/tinyasr/support.html
Terms: https://jasonpraful.github.io/tinyasr/terms.html

## Review notes

TinyASR is a keyboard extension. Please:

1. Install the app and open it once. Agree to the installer terms, including the indemnity and no-liability statement.
2. Allow Microphone if testing dictation.
3. Download at least one language pack, for example English. The app shows the pack size and asks for confirmation before downloading.
4. Add the keyboard in Settings → General → Keyboard → Keyboards → Add New Keyboard → TinyASR.
5. Typing works with Allow Full Access off. Confirm letters, numbers, space, return, delete, and the next-keyboard button.
6. For dictation, open TinyASR in that list and enable Allow Full Access. Full Access is required so the keyboard can load the on-device model and use the microphone.
7. In any text field, switch to TinyASR, dictate, then use the hide button or the keyboard-switch button.

The keyboard provides typed characters, a next-keyboard method, and remains usable without Full Access and without a network.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false`. The app uses only standard HTTPS for model downloads.

## Screenshots

Captured locally in `docs/screenshots/`. PNG, no alpha.

Required now:

- iPhone with Dynamic Island (medium): `iphone-17-*.png` at 1206×2622
- iPad 13-inch, because this app supports iPad: `ipad-13-*.png` at 2064×2752

Suggested order: live dictation, typing keyboard, idle dictation, home, languages.

Do not upload the pre-compliance IPA. Use only a Release archive built after the typing, installer, and legal changes.

## Required before submit

- [x] Paid Apple Developer Program membership active
- [ ] App Store Connect app record created for `com.jasonpraful.tinyasr`
- [x] App Group `group.com.jasonpraful.tinyasr` enabled on both App IDs
- [x] Privacy policy hosted at a public HTTPS URL
- [x] Support URL
- [x] Terms and indemnity URL
- [x] iPhone and iPad screenshots updated for typing keys and current UI
- [ ] Age rating questionnaire
- [x] Archive a Release build that includes the compliance changes
- [ ] Upload the Release build with Xcode or Transporter
- [ ] TestFlight pass on a physical iPhone, including Add Keyboard, typing without Full Access, and dictation with Full Access

## Not in this first submission

- Cloud transcription
- Accounts or sync
