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

  test('has something at its top edge from the first moment on, which is not to be seen', () {
    final body = page.substring(page.indexOf('<body>') + 6).trimLeft();
    expect(body, startsWith('<div id="top-edge" aria-hidden="true"></div>'), reason: 'before every script');
    expect(body, contains('<script>document.body.style.background = document.documentElement.style.background;'));
    final rule = RegExp(r'#top-edge \{([^}]*)\}').firstMatch(page)![1]!;
    final style = {
      for (final line in rule.split(';').map((l) => l.split(':')))
        if (line.length == 2) line[0].trim(): line[1].trim(),
    };
    expect(style, containsPair('position', 'fixed'));
    for (final side in ['top', 'left', 'right']) {
      expect(style, containsPair(side, '0'));
    }
    expect(int.parse(style['height']!.replaceFirst('px', '')), greaterThan(10));
    expect(style, containsPair('pointer-events', 'none'));
    expect(style, containsPair('background-color', 'inherit'));
    expect(style, containsPair('background-clip', 'text'));
    expect(page, isNot(contains('backdrop-filter')));
  });
}
