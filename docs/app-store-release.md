# Oakenkey App Store release prep

This is the working checklist for a first iOS App Store submission. Android Play listing can follow the same product copy.

## Product

- Name: Oakenkey Dictation Keyboard
- Home screen name: Oakenkey
- Subtitle: Free on-device dictation
- Bundle ID: `com.jasonpraful.oakenkey`
- Keyboard extension: `com.jasonpraful.oakenkey.keyboard`
- Version: 1.0.0 (7)
- Category: Productivity
- Price: free, no in-app purchases
- Dictation: unlimited, fully on-device, no subscription, no account, no cloud transcription

## Short description

Free unlimited dictation that stays on your device. Type or dictate into any app. Hold the oak key and talk, let go to finish, or tap it for a space.

## Description

Oakenkey Dictation Keyboard is a free keyboard for typing and on-device dictation. Dictation is unlimited. There is no subscription, no account, and no paid dictation tier. Speech is transcribed on your device and is not sent to a transcription server.

- Type letters, numbers, and punctuation
- Hold the oak key to talk and let go to finish, or tap it for a space
- Slide up while holding to keep listening hands-free
- Your words appear in the text field as you speak
- Tap Paste for your latest dictation or copied text, or touch and hold it for the history
- Search and insert emoji
- Tap the globe to move to the next keyboard

Speech recognition uses Apache-2.0 TinyASR models. Core runtime files ship with the app. Language packs are free downloads from Hugging Face after you confirm the size, and they stay on the device.

Oakenkey does not create an account and does not send audio to a transcription server.

Typing works without Allow Full Access and without a network connection. Dictation needs Allow Full Access, Microphone permission, and a downloaded language pack.

This is an independent keyboard. It is not affiliated with, endorsed by, or an official product of Telegram. TinyASR names the speech recognition engine used here.

The developer does not accept responsibility for Oakenkey. The installer requires agreement to the terms, including the no-liability and indemnity statement.

## Keywords

dictation,speech,keyboard,offline,voice,transcribe,on-device,typing,free

## Privacy nutrition labels

Select **Data Not Collected**.

Audio and typed text are processed on device. Language pack downloads are HTTPS file fetches to Hugging Face and do not include dictation or keystrokes. The privacy policy discloses that Hugging Face receives ordinary download request metadata such as IP address.

Privacy policy: https://jasonpraful.github.io/oakenkey/privacy.html
Support: https://jasonpraful.github.io/oakenkey/support.html
Terms: https://jasonpraful.github.io/oakenkey/terms.html

## Review notes

For the first update after 1.0.0 (7), add: the audio background mode is only for Picture in Picture. Choose Clipboard, Save, All Apps to see it: a silent film shows how to change one iOS setting and stays on screen over Settings. The app does not record in the background.

Oakenkey Dictation Keyboard is a keyboard extension. Please:

1. Install the app and open it once. Agree to the installer terms, including the indemnity and no-liability statement.
2. Allow Microphone if testing dictation.
3. Download at least one language pack, for example English. Language packs are free. The app shows the pack size and asks for confirmation before downloading.
4. Add the keyboard in Settings → General → Keyboard → Keyboards → Add New Keyboard → Oakenkey.
5. Typing works with Allow Full Access off. Confirm letters, numbers, space, return, delete, and the next-keyboard button.
6. For dictation, open Oakenkey in that list and enable Allow Full Access. Full Access is required so the keyboard can load the on-device model and use the microphone.
7. In any text field, switch to Oakenkey. Touch and hold the large oak key, speak, then let go to finish. A quick tap on the same key types a space. Use the globe key to switch keyboards.

The keyboard provides typed characters, a next-keyboard method, and remains usable without Full Access and without a network. Dictation is free, unlimited, and processed on the device. The app has no in-app purchases and no subscription.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false`. The app uses only standard HTTPS for model downloads.

## Screenshots

Captured locally in `docs/screenshots/`. PNG, no alpha.

Required now:

- iPhone with Dynamic Island (medium): `iphone-*.png` at 1206×2622
- iPad 13-inch, because this app supports iPad: `ipad-13-*.png` at 2064×2752

Order: dictation, keyboard, clipboard, emoji (iPhone only), home, languages.

Do not upload a build from the previous TinyASR listing. Use only a Release archive built for the Oakenkey bundle IDs after the rename.

## Required before submit

- [ ] Paid Apple Developer Program membership active
- [ ] App Store Connect app record created for `com.jasonpraful.oakenkey`
- [ ] App Group `group.com.jasonpraful.oakenkey` enabled on both App IDs
- [ ] Privacy policy hosted at a public HTTPS URL
- [ ] Support URL
- [ ] Terms and indemnity URL
- [ ] iPhone and iPad screenshots recaptured for Oakenkey
- [ ] Age rating questionnaire
- [ ] Archive a Release build for the Oakenkey bundle IDs
- [ ] Upload the Release build with Xcode or Transporter
- [ ] TestFlight pass on a physical iPhone, including Add Keyboard, typing without Full Access, and dictation with Full Access

## Not in this first submission

- Cloud transcription
- Accounts or sync
- In-app purchases or a paid dictation tier
