import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../core/text_layout.dart';

/// [lines] in a picture [down] points high and at least [across] wide, four pixels for each point.
Future<({int width, int height, double across, Uint8List rgba})> drawText(
  List<String> lines,
  double size,
  int colour,
  double across,
  double down,
) async {
  final canvas = web.HTMLCanvasElement(), pen = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
  // The app's own font, if it is there already, for the letters it has; the device's for the others.
  final font = '${size}px "Paperdesk Text", sans-serif';
  pen.font = font;
  final width = lines.map((l) => pen.measureText(l).width + 2 * textMargin).fold(across, math.max);
  final scale = math.min(4.0, 4000 / math.max(width, down));
  canvas
    ..width = (width * scale).ceil()
    ..height = (down * scale).ceil();
  pen
    ..scale(scale, scale)
    ..font = font
    ..fillStyle = '#${(colour & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'.toJS;
  for (final (i, l) in lines.indexed) {
    pen.fillText(l, textMargin, textMargin + (0.9 + i * lineHeight) * size);
  }
  final data = pen.getImageData(0, 0, canvas.width, canvas.height).data.toDart;
  final out = (
    width: canvas.width,
    height: canvas.height,
    across: width,
    rgba: Uint8List.view(data.buffer, data.offsetInBytes, data.length),
  );
  canvas.width = canvas.height = 0; // Safari gives the memory back only then
  return out;
}
