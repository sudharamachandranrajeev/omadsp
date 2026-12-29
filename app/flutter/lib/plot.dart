import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'client.dart';

const mint = Color(0xffb8f56a),
    sky = Color(0xff75d6ff),
    ink = Color(0xff0d1014),
    panel = Color(0xff181c21),
    edge = Color(0xff30353c),
    muted = Color(0xffa6afbc);
String hz(num n) => n >= 1000
    ? '${(n / 1000).toStringAsFixed(n % 1000 < 50 ? 0 : 1)}k'
    : n.round().toString();
String db(num n) => '${n > 0 ? "+" : ""}${n.toStringAsFixed(1)}';

class ResponsePlot extends CustomPainter {
  ResponsePlot(this.curve);
  final Json? curve;
  @override
  bool shouldRepaint(ResponsePlot old) => old.curve != curve;
  @override
  void paint(Canvas c, Size size) {
    final box = Rect.fromLTRB(34, 10, size.width - 16, size.height - 26);
    final grid = Paint()..color = edge;
    void label(String s, Offset p, bool center) {
      final t = TextPainter(
        text: TextSpan(
          text: s,
          style: const TextStyle(color: Color(0xffc4cbd4), fontSize: 12),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(c, p - Offset(center ? t.width / 2 : 0, t.height / 2));
    }

    double x(num f) => box.left + box.width * math.log(f / 20) / math.log(1000);
    double y(num g) => box.center.dy - g * box.height / 36;
    for (final gain in [-18, -12, -6, 0, 6, 12, 18]) {
      final dy = y(gain);
      c.drawLine(
        Offset(box.left, dy),
        Offset(box.right, dy),
        grid..color = gain == 0 ? const Color(0xff59616b) : edge,
      );
      label('${gain > 0 ? "+" : ""}$gain', Offset(0, dy), false);
    }
    for (final f in [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]) {
      if (box.width < 450 && [50, 200, 2000, 10000].contains(f)) continue;
      c.drawLine(Offset(x(f), box.top), Offset(x(f), box.bottom), grid);
      label(hz(f), Offset(x(f), box.bottom + 16), true);
    }
    if (curve == null) return;
    final freqs = curve!['freqs'] as List;
    c.save();
    c.clipRect(box.inflate(1));
    for (final side in ['left', 'right']) {
      final values = curve![side] as List?;
      if (values == null || values.isEmpty || values.length != freqs.length)
        continue;
      final color = side == 'left' ? mint : sky;
      final path = Path()..moveTo(x(freqs.first), y(values.first));
      for (var i = 1; i < values.length; i++) {
        path.lineTo(x(freqs[i]), y(values[i]));
      }
      final fill = Path.from(path)
        ..lineTo(box.right, box.bottom)
        ..lineTo(box.left, box.bottom)
        ..close();
      c.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: .32), color.withValues(alpha: 0)],
          ).createShader(box),
      );
      c.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2.4
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round,
      );
    }
    c.restore();
  }
}

class Peaks extends StatelessWidget {
  const Peaks(this.client, {super.key});
  final DspClient client;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Json>(
    valueListenable: client.levels,
    builder: (_, m, _) {
      final values = m['peak_db'] as List?;
      final hot = m['overload'] == true;
      return Column(
        children: [
          Row(
            children: [
              const Text(
                'Output',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Icon(Icons.circle, size: 8, color: hot ? Colors.redAccent : edge),
              const SizedBox(width: 6),
              Text(
                hot ? 'OVERLOAD' : 'dBFS',
                style: TextStyle(
                  fontSize: 11,
                  color: hot ? Colors.redAccent : muted,
                ),
              ),
            ],
          ),
          for (int i = 0; i < 2; i++)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Row(
                children: [
                  SizedBox(
                    width: 19,
                    child: Text(
                      i == 0 ? 'L' : 'R',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  Expanded(
                    child: CustomPaint(
                      size: const Size(double.infinity, 10),
                      painter: _Peak((values?[i] as num?)?.toDouble() ?? -100),
                    ),
                  ),
                  SizedBox(
                    width: 47,
                    child: Text(
                      values == null ? '—' : db(values[i]),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _Peak extends CustomPainter {
  _Peak(this.value);
  final double value;
  @override
  bool shouldRepaint(_Peak old) => old.value != value;
  @override
  void paint(Canvas c, Size s) {
    final p = Paint();
    for (int i = 0; i < 36; i++) {
      final fraction = (i + 1) / 36;
      p.color = fraction > (value + 60) / 60
          ? edge
          : i >= 34
          ? Colors.redAccent
          : i >= 30
          ? Colors.amber
          : mint;
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * s.width / 36, 0, s.width / 36 - 1.5, s.height),
          const Radius.circular(1),
        ),
        p,
      );
    }
  }
}
