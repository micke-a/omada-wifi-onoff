// Generates the app logo and launcher icon sources in assets/icon/.
//
//   dart run tool/generate_icons.dart
//   dart run flutter_launcher_icons
//
// The logo is a stop sign with a Wi-Fi symbol ("stop the Wi-Fi/internet"):
// a red octagon with a thin white inner ring and white Wi-Fi arcs, on a navy
// blue gradient. Shapes are rendered with signed distance fields, so edges
// are anti-aliased without supersampling.
//
// Outputs (1024 × 1024):
//   app_icon.png             full-bleed icon (iOS, legacy Android, in-app logo)
//   adaptive_background.png  gradient only (Android adaptive background layer)
//   adaptive_foreground.png  glyph on transparent, sized to the adaptive safe zone
//   adaptive_monochrome.png  octagon silhouette with the ring and Wi-Fi cut out
//                            (Android 13+ themed icons use alpha only)
//   logo.svg                 vector version of app_icon.png
//   store/google-play/icon-512.png, feature-graphic-1024x500.png (Play listing)
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

const size = 1024;

// Palette.
const bgTopLeft = (0x1E, 0x3A, 0x8A); // blue-900
const bgBottomRight = (0x0B, 0x1F, 0x4D); // deep navy
const stopRed = (0xDC, 0x26, 0x26); // red-600
const white = (0xFF, 0xFF, 0xFF);

// Glyph geometry in glyph units; origin = centre of the octagon, y down.
// The octagon has flat sides top/bottom/left/right, like a stop sign.
const apothem = 0.5; // centre → middle of a side
const ringApothem = 0.4525; // centre line of the white inner ring
const ringStroke = 0.032;
const wifiCenterY = 0.20; // centre of the Wi-Fi arcs (and the dot)
const arcRadii = [0.155, 0.284, 0.412];
const arcStroke = 0.077;
const arcHalfSpan = 45 * math.pi / 180;
const dotRadius = 0.058;

// Glyph bounding box: the octagon, 2 × apothem wide, centred on the origin.
const double glyphHalfWidth = apothem;
final double vertexRadius = apothem / math.cos(math.pi / 8);

void main() {
  final out = Directory('assets/icon')..createSync(recursive: true);

  // Full-bleed: octagon spans 78% of the icon width (clear of iOS corner masks).
  _write(out, 'app_icon.png', _render(background: true, glyphWidth: 0.78));
  _write(out, 'adaptive_background.png', _render(background: true, glyphWidth: null));
  // Adaptive: 108dp canvas, 72dp visible, 66dp safe circle. 0.55 keeps the
  // octagon's corners inside the safe circle while filling most of the icon.
  _write(out, 'adaptive_foreground.png', _render(background: false, glyphWidth: 0.55));
  _write(out, 'adaptive_monochrome.png',
      _render(background: false, glyphWidth: 0.55, monochrome: true));
  File('${out.path}/logo.svg').writeAsStringSync(_svg(glyphWidth: 0.78));
  print('wrote logo.svg');

  // Google Play listing graphics (not bundled in the app).
  final store = Directory('store/google-play')..createSync(recursive: true);
  // Hi-res icon: 512 × 512, full square (Play applies its own mask).
  _write(store, 'icon-512.png',
      img.copyResize(_render(background: true, glyphWidth: 0.78), width: 512, height: 512,
          interpolation: img.Interpolation.average));
  // Feature graphic: 1024 × 500, no transparency.
  _write(store, 'feature-graphic-1024x500.png',
      _render(background: true, glyphWidth: 0.62, width: 1024, height: 500).convert(numChannels: 3));

  final scale = 0.55 / (2 * glyphHalfWidth);
  print('adaptive: octagon corner at ${(vertexRadius * scale).toStringAsFixed(3)} '
      'of canvas from centre (safe circle 0.306, visible 0.333)');
}

void _write(Directory dir, String name, img.Image image) {
  File('${dir.path}/$name').writeAsBytesSync(img.encodePng(image));
  print('wrote $name');
}

/// Renders onto a [width] × [height] canvas. Geometry is measured in units of
/// the canvas height, centred horizontally, so wide canvases (the Play feature
/// graphic) get the same glyph proportions as square icons.
img.Image _render({
  required bool background,
  required double? glyphWidth,
  bool monochrome = false,
  int width = size,
  int height = size,
}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  final scale = glyphWidth == null ? 0.0 : glyphWidth / (2 * glyphHalfWidth);
  const aa = 1.0; // anti-alias width in pixels

  for (var py = 0; py < height; py++) {
    for (var px = 0; px < width; px++) {
      final u = (px + 0.5 - width / 2) / height + 0.5;
      final v = (py + 0.5) / height;

      // Straight (un-premultiplied) colour + alpha.
      var r = 0.0, g = 0.0, b = 0.0, a = 0.0;
      if (background) {
        final t = (((px + 0.5) / width + v) / 2).clamp(0.0, 1.0);
        r = _lerp(bgTopLeft.$1, bgBottomRight.$1, t);
        g = _lerp(bgTopLeft.$2, bgBottomRight.$2, t);
        b = _lerp(bgTopLeft.$3, bgBottomRight.$3, t);
        // Soft highlight behind the glyph.
        final glow = math.max(0.0, 1 - math.sqrt(math.pow(u - 0.5, 2) + math.pow(v - 0.45, 2)) / 0.55);
        r += glow * glow * 24;
        g += glow * glow * 24;
        b += glow * glow * 24;
        a = 1;
      }

      if (glyphWidth != null) {
        // Canvas → glyph units, octagon centred on the canvas.
        final gx = (u - 0.5) / scale;
        final gy = (v - 0.5) / scale;
        final pxPerUnit = height * scale;

        final octCov = _cov(_octagonDist(gx, gy, apothem) * pxPerUnit, aa);
        final ringCov = _cov(((_octagonDist(gx, gy, ringApothem)).abs() - ringStroke / 2) * pxPerUnit, aa);
        final wifiCov = _cov(_wifiDist(gx, gy) * pxPerUnit, aa);
        final whiteCov = math.max(ringCov, wifiCov);

        if (monochrome) {
          // Alpha-only: the octagon with the white parts cut out.
          final alpha = (octCov * (1 - whiteCov)).clamp(0.0, 1.0);
          (r, g, b, a) = (255.0, 255.0, 255.0, alpha);
        } else {
          (r, g, b, a) = _over((r, g, b, a), stopRed, octCov);
          (r, g, b, a) = _over((r, g, b, a), white, whiteCov * octCov);
        }
      }

      image.setPixelRgba(px, py, r.round().clamp(0, 255), g.round().clamp(0, 255),
          b.round().clamp(0, 255), (a * 255).round().clamp(0, 255));
    }
  }
  return image;
}

/// Source-over compositing of [color] at coverage [cov] in straight alpha.
(double, double, double, double) _over((double, double, double, double) dst, (int, int, int) color, double cov) {
  if (cov <= 0) return dst;
  final (dr, dg, db, da) = dst;
  final outA = cov + da * (1 - cov);
  if (outA <= 0) return (0, 0, 0, 0);
  double mix(int c, double d) => (c * cov + d * da * (1 - cov)) / outA;
  return (mix(color.$1, dr), mix(color.$2, dg), mix(color.$3, db), outA);
}

double _lerp(int a, int b, double t) => a + (b - a) * t;

/// Coverage from a signed distance in pixels.
double _cov(double distPx, double aa) => (0.5 - distPx / aa).clamp(0.0, 1.0);

/// Signed distance to a regular octagon with flat sides on the axes and
/// diagonals (exact inside and along the sides; corners are close enough for
/// one-pixel anti-aliasing).
double _octagonDist(double x, double y, double a) {
  final ax = x.abs(), ay = y.abs();
  return math.max(math.max(ax, ay), (ax + ay) / math.sqrt2) - a;
}

/// Distance to a circular arc centred on (0, [cy]), opening upwards, with
/// round caps. Angle 0 = straight up.
double _arcDist(double x, double y, double cy, double radius, double stroke, double halfSpan) {
  final dy = y - cy;
  final angle = math.atan2(x, -dy); // 0 = up, ±π = down
  if (angle.abs() <= halfSpan) return (math.sqrt(x * x + dy * dy) - radius).abs() - stroke / 2;
  final ea = angle >= 0 ? halfSpan : -halfSpan;
  final ex = radius * math.sin(ea), ey = cy - radius * math.cos(ea);
  return math.sqrt(math.pow(x - ex, 2) + math.pow(y - ey, 2)) - stroke / 2;
}

double _wifiDist(double x, double y) {
  var d = math.sqrt(x * x + math.pow(y - wifiCenterY, 2)) - dotRadius;
  for (final radius in arcRadii) {
    d = math.min(d, _arcDist(x, y, wifiCenterY, radius, arcStroke, arcHalfSpan));
  }
  return d;
}

String _svg({required double glyphWidth}) {
  final s = glyphWidth / (2 * glyphHalfWidth) * size;
  double X(double gx) => size / 2 + gx * s;
  double Y(double gy) => size / 2 + gy * s;
  String f(double v) => v.toStringAsFixed(1);
  String hex((int, int, int) c) =>
      '#${[c.$1, c.$2, c.$3].map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';

  String octagon(double a) {
    final rv = a / math.cos(math.pi / 8);
    return [
      for (var i = 0; i < 8; i++)
        () {
          final t = math.pi / 8 + i * math.pi / 4;
          return '${f(X(rv * math.cos(t)))},${f(Y(rv * math.sin(t)))}';
        }(),
    ].join(' ');
  }

  String arc(double radius) {
    final dx = radius * math.sin(arcHalfSpan), dy = radius * math.cos(arcHalfSpan);
    return 'M${f(X(-dx))} ${f(Y(wifiCenterY - dy))} '
        'A${f(radius * s)} ${f(radius * s)} 0 0 1 ${f(X(dx))} ${f(Y(wifiCenterY - dy))}';
  }

  return '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $size $size" width="$size" height="$size">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="${hex(bgTopLeft)}"/>
      <stop offset="1" stop-color="${hex(bgBottomRight)}"/>
    </linearGradient>
    <radialGradient id="glow" cx="0.5" cy="0.45" r="0.55">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.09"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="$size" height="$size" fill="url(#bg)"/>
  <rect width="$size" height="$size" fill="url(#glow)"/>
  <polygon points="${octagon(apothem)}" fill="${hex(stopRed)}"/>
  <polygon points="${octagon(ringApothem)}" fill="none" stroke="${hex(white)}" stroke-width="${f(ringStroke * s)}"/>
  <g fill="none" stroke="${hex(white)}" stroke-width="${f(arcStroke * s)}" stroke-linecap="round">
    ${arcRadii.map((r) => '<path d="${arc(r)}"/>').join('\n    ')}
  </g>
  <circle cx="${f(X(0))}" cy="${f(Y(wifiCenterY))}" r="${f(dotRadius * s)}" fill="${hex(white)}"/>
</svg>
''';
}
