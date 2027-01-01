import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdesk/ui/glass/glass_look.dart';

/// The page around the browser version, which decides how an iPad draws its status bar.
void main() {
  final page = File('web/index.html').readAsStringSync();

  test('has the colour of the top bar of the app, also on a device set to dark', () {
    final colour = '#${GlassLook.light.strip.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
    expect(GlassLook.light.theme.colorScheme.surface, GlassLook.light.strip);
    expect(page, contains('<meta name="theme-color" content="$colour">'));
    expect(page, contains('html, body { background: $colour; }'));
    expect(page, contains('<meta name="color-scheme" content="light">'));
    expect(page, isNot(contains('prefers-color-scheme')));
  });

  test('tells the app about the parts of the screen that the iPad covers', () {
    expect(page, contains('viewport-fit=cover'));
  });
}
