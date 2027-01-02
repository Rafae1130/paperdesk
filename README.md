# Paperdesk

Paperdesk is an app for reading, marking up and organising PDFs such as research papers and books. It runs on Windows, Linux and the iPad, and it keeps your devices in step through your own Google Drive.

- **Marks:** highlighter, pen, notes, text on the page and an eraser, with undo and redo.
- **Library:** folders and subfolders, and a sign beside each paper that shows whether it is synced. What you delete stays in the app's Trash for 30 days and then goes to the trash of Google Drive, which keeps it for another 30.
- **Sync:** your marks travel between your devices within seconds. The PDF in your Drive gets the marks too, so any other PDF program shows them.
- **Live:** two devices that have the same paper open on the same network connect by themselves, and a stroke shows on the other one in about a tenth of a second or less. The button with the two screens lists the devices that were found.
- **Offline:** everything works without a connection and is synced later.
- **Chat:** ask GPT or Claude about a passage, a paper or a whole folder, using a subscription you already have.
- **Talking:** ask the chat by voice and hear the answer. An arrow sends what you said at once. Closed meanwhile, the chat becomes a small moving circle; press it to open the chat again.
- **Problems:** crashes, errors and lags are listed on the device (cloud sign, "Problems on this device"), to look at, copy or empty. The list is sent nowhere and holds no names of papers or people and nothing that you write, ask or say.
- **Paper search:** look for papers by topic and download the free ones straight into a folder.
- **Themes:** eight of them. The pages, and ink that would be hard to see, change with the theme.

## Install

There are no ready-made downloads yet, so you build the app yourself. Each guide goes through all the steps:

- [Windows](docs/install-windows.md)
- [Linux](docs/install-linux.md)
- [iPad and iPhone](docs/install-ios.md)

To sync, you also need a Google client of your own, which is free. [Connecting Google Drive](docs/google-drive.md) explains how to make one. Without it, Paperdesk works on one device only.

There is an Android version as well (`flutter build apk --release`). It needs a signing key of your own in `android/key.properties`, and it has not been tried on a real phone or tablet with Google Drive yet.

## Chat

- **GPT** works on every device. Open the chat beside a paper and sign in with your ChatGPT account. It was tried with a Plus plan.
- **Claude** works on Windows and Linux. It needs the [Claude Code](https://claude.com/claude-code) program on the same computer, signed in with your Claude subscription.

Two buttons under the question choose the model and how long it thinks. The chat opens at the right edge; drag it by its upper end to move it anywhere, and by a lower corner to change its size.

To talk instead of typing, press the microphone in the question field and speak once it says "Listening". It understands English. Your speech is turned into text on your own device, and only the text is sent, like a typed question. The first time, the app downloads what it needs for that, about 70 MB (about 80 MB on the iPad).

Nothing is sent to an AI until you ask a question. Papers and folders can be marked "Never send to an AI".

## Where your files are

Your PDFs and marks are stored on your device and, if you connect it, in your own Google Drive. Paperdesk has no server of its own and no tracking. It asks Google only for access to the files it adds itself, so it cannot see the rest of your Drive. The details are in the [privacy page](web/privacy.html) of the iPad version.

## Working on the code

The app is written in Dart with [Flutter](https://flutter.dev). `lib/core` holds the library, the marks and the syncing, `lib/ui` the screens, `lib/ai` the chat, `lib/find` the paper search, and `web/_worker.js` the small sign-in helper of the iPad version.

`bash tool/check.sh` runs the formatter, the analyser and all tests. It needs Flutter and Node.js, and `flutter pub get` once before the first run. The tests use stand-ins for Google Drive, OpenAI and Claude, so they need no accounts.

## Licence

[MIT](LICENSE). The font Liberation Sans and the code in `lib/vendor` have their own licences beside them. The packages in `packages` are changed copies and have their licences in their folders. The voice chat downloads [Moonshine](https://github.com/moonshine-ai/moonshine), [Silero VAD](https://github.com/snakers4/silero-vad) and [ONNX Runtime](https://github.com/microsoft/onnxruntime), all under the MIT licence. `web/sqlite3.wasm` comes from [sqlite3.dart](https://github.com/simolus3/sqlite3.dart), under the [MIT licence of its author](docs/licences/sqlite3.dart.txt).
