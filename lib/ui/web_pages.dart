/// The pages of a paper in the web version, which the browser scrolls. Installed apps use the library's viewer instead.
library;

export 'web/no_pages.dart' if (dart.library.js_interop) 'web/pages_view.dart';
