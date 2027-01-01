/// What an installed app and a browser do differently: where the library and the PDFs are kept.
library;

export 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';
