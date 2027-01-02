/// The microphone and the voice of this device.
library;

export 'voice_io.dart' if (dart.library.js_interop) 'voice_web.dart';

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

  /// It is over.
  void failed(String why);
}

/// Turns speech into text on this device, and reads text aloud. Nothing that is said leaves the device.
abstract interface class Voice {
  /// To be called at once when the user presses a button: a browser gives the microphone and lets a page speak only then.
  void open(VoiceNews news);

  /// Whether what is said now is meant for the app.
  void listen(bool on);
  void say(String text);

  /// Ends what is being read aloud.
  void hush();
  void close();
}
