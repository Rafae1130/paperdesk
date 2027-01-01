/// A field for pasting a long address. In the browser version it is the browser's own: pasting into that is known to work on an iPad,
/// while reading the clipboard with a button is refused there.
library;

export 'paste_field_app.dart' if (dart.library.js_interop) 'paste_field_web.dart';
