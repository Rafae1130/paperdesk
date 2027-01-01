import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../core/text_layout.dart';

/// [lines] in a picture [down] points high and at least [across] wide, four pixels for each point.
Future<({int width, int height, double across, Uint8List rgba})> drawText(
  List<String> lines,
  double size,
  int colour,
  double across,
  double down,
) async {
  final texts = [
    for (final l in lines)
      (ParagraphBuilder(ParagraphStyle(fontFamily: 'Liberation Sans', fontSize: size))
            ..pushStyle(TextStyle(color: Color(colour | 0xFF000000), fontSize: size))
            ..addText(l))
          .build()
        ..layout(const ParagraphConstraints(width: double.infinity)),
  ];
  final width = texts.map((t) => t.longestLine + 2 * textMargin).fold(across, math.max);
  final scale = math.min(4.0, 4000 / math.max(width, down));
  final recorder = PictureRecorder(), canvas = Canvas(recorder)..scale(scale);
  for (final (i, t) in texts.indexed) {
    canvas.drawParagraph(t, Offset(textMargin, textMargin + (0.9 + i * lineHeight) * size - t.alphabeticBaseline));
  }
  final w = (width * scale).ceil(), h = (down * scale).ceil();
  final picture = recorder.endRecording(), image = await picture.toImage(w, h);
  final data = (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!;
  image.dispose();
  picture.dispose();
  return (width: w, height: h, across: width, rgba: data.buffer.asUint8List());
}
