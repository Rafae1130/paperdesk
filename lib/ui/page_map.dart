import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/annotation.dart';
import '../core/text_layout.dart';
import 'page_text.dart';

/// Between pixels on the page as shown and stored PDF points (page unrotated, origin bottom-left).
class PageMap {
  const PageMap(this.page, this.size);

  /// One pixel per point.
  PageMap.points(this.page) : size = Size(page.width, page.height);

  final PdfPage page;
  final Size size;

  /// Pixels per point.
  double get scale => size.height / page.height;

  Pt toPage(Offset o) {
    final p = o.toPdfPoint(page: page, scaledPageSize: size);
    return (x: p.x, y: p.y);
  }

  Offset toView(Pt p) => PdfPoint(p.x, p.y).toOffset(page: page, scaledPageSize: size);
  Rect viewRect(Box b) => Rect.fromPoints(toView((x: b.l, y: b.b)), toView((x: b.r, y: b.t)));
  Box pageBox(Rect r) => Box.around([toPage(r.topLeft), toPage(r.bottomRight)]);

  /// The box for text whose top left corner is wanted at [topLeft].
  Box boxFor(Offset topLeft, String text, double fontSize) {
    final at = topLeft / scale, page = size / scale;
    final b = placeText(text, fontSize, at.dx, at.dy, page.width, page.height);
    return pageBox(Rect.fromLTWH(b.x * scale, b.y * scale, b.width * scale, b.height * scale));
  }

  /// [a] moved by [by] pixels, but not off the page. Text wraps anew in the room it has there.
  Annotation shifted(Annotation a, Offset by) {
    final r = viewRect(a.bounds), to = r.topLeft + by;
    if (a is TextBox) return a.withText(a.text, boxFor(to, a.text, a.fontSize));
    double within(double at, double most) => most <= 0 ? 0 : at.clamp(0, most);
    final x = within(to.dx, size.width - r.width), y = within(to.dy, size.height - r.height);
    final from = toPage(r.topLeft), end = toPage(Offset(x, y));
    return a.moved(end.x - from.x, end.y - from.y);
  }

  /// The text between two points, or the area itself on a page without text, such as a scan. [words]: only whole ones.
  ({List<Box> lines, String text})? marked(PageText? text, Offset from, Offset to, {bool words = false}) {
    if (text == null || text.chars.every((c) => c.width <= 0)) {
      return (lines: [pageBox(Rect.fromPoints(from, to))], text: '');
    }
    final a = nearestChar(text.chars, toPage(from), words ? 200 : 24), b = nearestChar(text.chars, toPage(to), 200);
    if (a == null || b == null) return null;
    if (!words) return text.between(a, b);
    var (first, last) = a < b ? (a, b) : (b, a);
    final all = text.text, end = math.min(all.length, text.chars.length);
    bool letter(int i) => i >= 0 && i < end && all.codeUnitAt(i) > 32;
    while (letter(first - 1) && letter(first)) {
      first--;
    }
    while (letter(last + 1) && letter(last)) {
      last++;
    }
    return text.between(first, last);
  }

  /// What a box between two points takes of the page; null if that is next to nothing.
  ({List<Box> lines, String text})? area(Offset from, Offset to) {
    final on = Rect.fromPoints(from, to).intersect(Offset.zero & size);
    return on.width <= 6 * scale || on.height <= 6 * scale ? null : (lines: [pageBox(on)], text: '');
  }

  /// A new note whose top left corner is at [at].
  Annotation noteAt(Offset at, {required String id, required String text}) {
    final p = toPage(at);
    final note = Note(id: id, page: page.pageNumber, color: Note.colour, at: (x: p.x, y: p.y - Note.size), text: text);
    return shifted(note, Offset.zero);
  }
}
