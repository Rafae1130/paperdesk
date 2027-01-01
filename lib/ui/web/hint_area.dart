import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'hand.dart' show ExactPlace;

/// Shows what the buttons in [child] are for, as a part of the web page. The library's own hints would lie on a canvas over the pages, as
/// large as the screen, and as long as one is there each swipe waits for the program (see OptionsBar). They keep their words for screen
/// readers, and from those this takes what it shows.
class HintArea extends StatefulWidget {
  const HintArea({super.key, required this.child});
  final Widget child;

  @override
  State<HintArea> createState() => _HintAreaState();
}

typedef _Hint = ({String text, Rect place});

class _HintAreaState extends State<HintArea> {
  final _box = web.HTMLDivElement();
  _Hint? _shown;

  /// Of the button that was just pressed: not again until the mouse or the pen has been elsewhere.
  _Hint? _done;
  Timer? _over;

  /// The mouse or the pen is on one of the tools that are parts of the web page. The app hears of that too, and finds no button there.
  bool _onTools = false;

  late final JSExportedDartFunction _elsewhere = ((web.PointerEvent e) {
    // The tools that are parts of the web page themselves, where there is no room for their names.
    if (e.type == 'pointermove') _onTools = false;
    if (e.type == 'pointermove' && e.pointerType != 'touch' && e.buttons == 0) {
      final b = e.target.isA<web.Element>() ? (e.target as web.Element).closest('.narrow [data-hint]') : null;
      _onTools = b != null;
      if (b != null) {
        final r = b.getBoundingClientRect();
        return _show((text: b.getAttribute('data-hint')!, place: Rect.fromLTWH(r.x, r.y, r.width, r.height)));
      }
    }
    final h = _shown;
    if (h == null) return;
    // The app does not hear of a mouse or a pen that has gone on to the pages, or out of the window.
    final gone = switch (e.type) {
      'pointermove' => e.pointerType != 'touch' && !h.place.contains(Offset(e.exactX, e.exactY)),
      'pointerleave' => e.target == web.document.documentElement,
      _ => true,
    };
    if (e.type == 'pointerdown') _done = h;
    if (gone) _hide();
  }).toJS;

  static const _events = ['pointermove', 'pointerdown', 'pointerleave', 'wheel'];

  @override
  void initState() {
    super.initState();
    _box
      ..className = 'paper-tip'
      ..setAttribute('aria-hidden', 'true')
      ..style.cssText =
          'position: fixed; left: 0; top: 0; z-index: 9; pointer-events: none; box-sizing: border-box; border-radius: 4px; '
          'white-space: nowrap; font-family: Arial, Helvetica, sans-serif; letter-spacing: .25px; opacity: 0; transition: opacity 100ms';
    web.document.body!.append(_box);
    for (final e in _events) {
      web.document.documentElement!.addEventListener(
        e,
        _elsewhere,
        web.AddEventListenerOptions(capture: true, passive: true),
      );
    }
  }

  @override
  void dispose() {
    _over?.cancel();
    for (final e in _events) {
      web.document.documentElement!.removeEventListener(e, _elsewhere, web.EventListenerOptions(capture: true));
    }
    _box.remove();
    super.dispose();
  }

  _Hint? _hintAt(Offset at) {
    final under = HitTestResult();
    WidgetsBinding.instance.hitTestInView(under, at, View.of(context).viewId);
    for (final h in under.path) {
      if (h.target case final RenderSemanticsAnnotations r) {
        final text = r.properties.tooltip ?? '';
        if (text.isNotEmpty) return (text: text, place: r.localToGlobal(Offset.zero) & r.size);
      }
    }
    return null;
  }

  void _hide() {
    _over?.cancel();
    _shown = null;
    _box.style.opacity = '0';
  }

  void _show(_Hint? h) {
    if (h != _done) _done = null;
    if (h == null || h == _done) return _hide();
    if (h == _shown) return;
    _over?.cancel();
    _shown = h;
    // Looks and lies as the library's own.
    final dark = Theme.of(context).brightness == Brightness.dark;
    final small = switch (Theme.of(context).platform) {
      TargetPlatform.macOS || TargetPlatform.linux || TargetPlatform.windows => true,
      _ => false,
    };
    final high = small ? 24 : 32, screen = MediaQuery.sizeOf(context);
    _box
      ..textContent = h.text
      ..style.background = dark ? 'rgba(255, 255, 255, .9)' : 'rgba(97, 97, 97, .9)'
      ..style.color = dark ? 'black' : 'white'
      ..style.font = small ? '12px/16px Arial, Helvetica, sans-serif' : '14px/24px Arial, Helvetica, sans-serif'
      ..style.padding = small ? '4px 8px' : '4px 16px';
    final wide = _box.offsetWidth, below = h.place.center.dy + 24;
    final x = (h.place.center.dx - wide / 2).clamp(10.0, math.max(10.0, screen.width - 10 - wide));
    final y = below + high <= screen.height - 10 ? below : h.place.center.dy - 24 - high;
    _box.style
      ..transform = 'translate(${x.round()}px, ${y.round()}px)'
      ..opacity = '1';
  }

  @override
  Widget build(BuildContext context) => TooltipTheme(
    // Never by themselves.
    data: TooltipTheme.of(context)
        .copyWith(waitDuration: const Duration(days: 1), triggerMode: TooltipTriggerMode.manual),
    child: Listener(
      onPointerHover: (e) => _onTools ? null : _show(_hintAt(e.position)),
      child: RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          // A finger that rests on a button wants to know what it is for, and does not press it.
          _RestOnButton: GestureRecognizerFactoryWithHandlers<_RestOnButton>(
            _RestOnButton.new,
            (g) => g
              ..isButton = ((at) => _hintAt(at) != null)
              ..onLongPressStart = ((d) => _show(_hintAt(d.globalPosition)))
              ..onLongPressUp = () => _over = Timer(const Duration(milliseconds: 1500), _hide),
          ),
        },
        child: widget.child,
      ),
    ),
  );
}

class _RestOnButton extends LongPressGestureRecognizer {
  _RestOnButton() : super(supportedDevices: {...PointerDeviceKind.values}..remove(PointerDeviceKind.mouse));

  bool Function(Offset at)? isButton;

  @override
  bool isPointerAllowed(PointerDownEvent event) => super.isPointerAllowed(event) && isButton!(event.position);
}
