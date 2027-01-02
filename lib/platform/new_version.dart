import 'package:flutter/foundation.dart';

export 'new_version_none.dart' if (dart.library.js_interop) 'new_version_web.dart';

/// A newer version of the app on its way to this device: how much of its [size] in bytes is here, 0 to 1, and whether it can be started.
typedef NewVersion = ({double part, int size, bool ready});

/// Null as long as there is none. Only a browser fetches one by itself.
final newVersion = ValueNotifier<NewVersion?>(null);
