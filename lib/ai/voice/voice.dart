/// The microphone and the voice of this device.
library;

export 'voice_io.dart' if (dart.library.js_interop) 'voice_web.dart';

/// Why nothing that is said can be written down. [why] comes from the system, and is told unless it is only the connection.
String noEars(String? why) =>
    why == null ||
        RegExp('load failed|failed to fetch|network|socket|http|handshake|timeout', caseSensitive: false).hasMatch(why)
    ? 'What turns speech into text could not be fetched. The first time it needs the internet.'
    : 'Turning speech into text does not work on this device: $why';

/// What a [Voice] tells.
abstract interface class VoiceNews {
  /// So much of what it needs is here, when it is used for the first time.
  void getting(double part);

  /// From now on it hears.
  void ready();

  /// Somebody begins or ends to speak.
  void speaks(bool on);
  void loud(double level);

  /// What was said, as text.
  void said(String text);

  /// All that was to be read aloud has been.
  void silent();

  /// The browser needs another press to start the microphone.
  void needsTap();

  /// It is over.
  void failed(String why);
}

/// Turns speech into text on this device, and reads text aloud. Nothing that is said leaves the device.
abstract interface class Voice {
  /// To be called at once when the user presses a button: a browser gives the microphone and lets a page speak only then.
  void open(VoiceNews news);

  /// Whether what is said now is meant for the app.
  void listen(bool on);

  /// The user has finished: what was said so far becomes text at once, without waiting for a pause.
  void finish();
  void say(String text);

  /// Ends what is being read aloud.
  void hush();
  void close();
}
