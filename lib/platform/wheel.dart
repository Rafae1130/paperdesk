import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'keyboard.dart';

/// Flutter takes the step of a mouse wheel on Windows in the pixels of the screen. With a screen set to 150 % a page then moved by two thirds of
/// what it does in a browser. Here one notch is as long everywhere, 100 points with Windows' usual setting.
class AppBinding extends WidgetsFlutterBinding with LeavesField {
  @override
  void handlePointerEvent(PointerEvent event) => super.handlePointerEvent(
    defaultTargetPlatform == TargetPlatform.windows && !kIsWeb
        ? fullStep(event, platformDispatcher.view(id: event.viewId)?.devicePixelRatio ?? 1)
        : event,
  );
}

PointerEvent fullStep(PointerEvent e, double screen) => e is! PointerScrollEvent || e.kind != PointerDeviceKind.mouse
    ? e
    : PointerScrollEvent(
        viewId: e.viewId,
        timeStamp: e.timeStamp,
        kind: e.kind,
        device: e.device,
        position: e.position,
        scrollDelta: e.scrollDelta * screen,
        embedderId: e.embedderId,
      );
