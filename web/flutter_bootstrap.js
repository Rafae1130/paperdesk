{{flutter_js}}
{{flutter_build_config}}
// Without Flutter's own service worker: it would keep replacing ours (sw.js), and the page would reload for ever.
_flutter.loader.load();
