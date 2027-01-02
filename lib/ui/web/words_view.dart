import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../page_map.dart';
import '../reader_controller.dart';

const _font = 'Arial, Helvetica, sans-serif';
final _ruler = web.HTMLCanvasElement().getContext('2d') as web.CanvasRenderingContext2D;
const _escape = HtmlEscape();
bool _styled = false;

/// A page's words, invisible over its picture, so that the browser's own way to select text works: a long press and its handles
/// on a tablet, the mouse on a computer.
class WordsView {
  WordsView(this.map) {
    // `paper-marking` stands on the pages' area while a tool is used, which takes the pen and the mouse for itself.
    if (!_styled) {
      _styled = true;
      web.document.head!.append(
        web.HTMLStyleElement()
          ..textContent =
              '.paper-words { position: absolute; left: 0; top: 0; transform-origin: 0 0; color: transparent; '
              'font: 100px $_font; line-height: 1; -webkit-user-select: text; user-select: text; '
              '-webkit-touch-callout: default; -webkit-text-size-adjust: none; cursor: default } '
              '.paper-marking .paper-words { display: none } '
              // While the chat is moved or made larger over them (PageGlide).
              '.paper-resting .paper-words { content-visibility: hidden } '
              '.paper-words span { position: absolute; white-space: pre; transform-origin: 0 0; cursor: text } '
              '.paper-words ::selection { background: rgba(30, 110, 230, 0.3); color: transparent }',
      );
    }
    element
      ..className = 'paper-words'
      ..setAttribute('data-page', '${map.page.pageNumber}');
    element.style
      ..width = '${map.size.width}px'
      ..height = '${map.size.height}px';
  }

  /// At one pixel per point.
  final PageMap map;
  final element = web.HTMLDivElement();

  /// Null until it has come.
  PageText? text;

  set scale(double s) => element.style.transform = 'scale($s)';

  /// One element for each word with its space; `data-at` is the place of its first letter in the page's text.
  void fill(PageText text) {
    this.text = text;
    final all = text.text, chars = text.chars, html = StringBuffer();
    _ruler.font = '100px $_font';
    void word(int from, int to) {
      var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
      for (var i = from; i < to; i++) {
        if (chars[i].width <= 0 || chars[i].height <= 0) continue;
        final v = map.viewRect(chars[i]);
        if (v.left < l) l = v.left;
        if (v.top < t) t = v.top;
        if (v.right > r) r = v.right;
        if (v.bottom > b) b = v.bottom;
      }
      if (r <= l || b <= t) return;
      final w = all.substring(from, to).replaceAll(RegExp(r'[\u0000-\u001f]'), ' ');
      final wide = _ruler.measureText(w).width;
      if (wide <= 0) return;
      final sx = (r - l) / wide, sy = (b - t) / 100;
      html.write(
        '<span data-at="$from" style="left:${l.toStringAsFixed(2)}px;top:${t.toStringAsFixed(2)}px;'
        'transform:scale(${sx.toStringAsFixed(5)},${sy.toStringAsFixed(5)})">${_escape.convert(w)}</span>',
      );
    }

    bool blank(int i) => all.codeUnitAt(i) <= 32;
    final end = all.length < chars.length ? all.length : chars.length;
    var from = 0;
    for (var i = 1; i <= end; i++) {
      if (i < end && !(blank(i - 1) && !blank(i))) {
        // A word can also go on in the next line, without a space.
        final a = chars[i - 1], b = chars[i];
        if (a.height <= 0 || b.height <= 0 || (a.b < b.t && b.b < a.t)) continue;
      }
      word(from, i);
      from = i;
    }
    element.innerHTML = '$html'.toJS;
  }
}

/// What is selected now: for each page the first letter and the one after the last.
List<({int page, int from, int to})> selectedWords() {
  final s = web.window.getSelection();
  if (s == null || s.isCollapsed || s.rangeCount == 0) return const [];
  final range = s.getRangeAt(0), out = <({int page, int from, int to})>[];
  final layers = web.document.querySelectorAll('.paper-words');
  for (var i = 0; i < layers.length; i++) {
    final layer = layers.item(i)! as web.HTMLElement;
    if (!range.intersectsNode(layer)) continue;
    int? from, to;
    for (var e = layer.firstElementChild; e != null; e = e.nextElementSibling) {
      if (!range.intersectsNode(e)) continue;
      final at = int.parse(e.getAttribute('data-at')!), text = e.firstChild!;
      final length = text.textContent!.length;
      // Where the selection begins or ends within this word.
      final a = range.startContainer == text ? range.startOffset : 0;
      final b = range.endContainer == text ? range.endOffset : length;
      if (b <= a) continue;
      from ??= at + a;
      to = at + b;
    }
    if (from != null && to != null) out.add((page: int.parse(layer.getAttribute('data-page')!), from: from, to: to));
  }
  return out..sort((a, b) => a.page - b.page);
}
