import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class ProcessedImage {
  const ProcessedImage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.rotationDeg,
    required this.gamma,
    this.multiBookHint = false,
    this.bookCountHint,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int rotationDeg;
  final double gamma;
  final bool multiBookHint;
  final int? bookCountHint;
}

class NormalizedCrop {
  const NormalizedCrop(this.left, this.top, this.right, this.bottom);
  final double left;
  final double top;
  final double right;
  final double bottom;
}

abstract class ImageProcessor {
  Future<ProcessedImage> process(Uint8List bytes, {int? forcedRotationDeg});
}

/// 支持按外部规划（AI 旋转 + 裁框）处理图片；裁框坐标基于旋转前的原图。
abstract class PlannedImageProcessor {
  Future<ProcessedImage> processPlanned(
    Uint8List bytes, {
    int? forcedRotationDeg,
    NormalizedCrop? crop,
  });
}

/// 用户手动修正处理结果：在已处理图上追加旋转、按归一化坐标裁剪并调整亮度。
abstract class ManualImageEditor {
  Future<ProcessedImage> editImage({
    required Uint8List bytes,
    int rotationDeltaDeg = 0,
    double cropLeft = 0,
    double cropTop = 0,
    double cropRight = 1,
    double cropBottom = 1,
    double gamma = 1.0,
  });
}

abstract class OrientationDetector {
  int detectRotationDeg(img.Image image);
}

/// OCR 方向检测失败时的兜底：与早期 Python 程序一致，保持原方向（0°）不做猜测旋转。
/// 旧版“横图一律转 90°”会把本来正向的横版照片转歪，因此不再使用。
class HeuristicOrientationDetector implements OrientationDetector {
  const HeuristicOrientationDetector();

  @override
  int detectRotationDeg(img.Image image) => 0;
}

/// 纯 Dart 图像处理器：解码/旋转/裁边/提亮/jpeg 编码都在后台 Isolate 执行，
/// 避免大图处理阻塞 UI（否则 12MP 图片会让界面卡死/ANR）。
class DartImageProcessor implements ImageProcessor, ManualImageEditor, PlannedImageProcessor {
  DartImageProcessor({
    this.marginRatio = 0.035,
    this.gamma = 1.03,
    this.jpegQuality = 95,
  });

  final double marginRatio;
  final double gamma;
  final int jpegQuality;

  @override
  Future<ProcessedImage> process(Uint8List bytes, {int? forcedRotationDeg}) {
    return _runProcess(bytes, forcedRotationDeg: forcedRotationDeg, crop: null);
  }

  @override
  Future<ProcessedImage> processPlanned(
    Uint8List bytes, {
    int? forcedRotationDeg,
    NormalizedCrop? crop,
  }) {
    return _runProcess(bytes, forcedRotationDeg: forcedRotationDeg, crop: crop);
  }

  Future<ProcessedImage> _runProcess(
    Uint8List bytes, {
    int? forcedRotationDeg,
    NormalizedCrop? crop,
  }) async {
    final margin = marginRatio;
    final g = gamma;
    final q = jpegQuality;
    final rotation = forcedRotationDeg;
    final cropList = crop == null ? null : [crop.left, crop.top, crop.right, crop.bottom];
    try {
      final map = await Isolate.run<Map<String, Object>>(() {
        return _processImageSync({
          'bytes': bytes,
          'rotation': rotation,
          'margin': margin,
          'gamma': g,
          'quality': q,
          'crop': cropList,
        });
      });
      return ProcessedImage(
        bytes: map['bytes'] as Uint8List,
        width: map['width'] as int,
        height: map['height'] as int,
        rotationDeg: map['rotationDeg'] as int,
        gamma: map['gamma'] as double,
        multiBookHint: map['multiBook'] == true,
        bookCountHint: (map['bookCount'] as int?) == null || (map['bookCount'] as int) <= 0 ? null : map['bookCount'] as int,
      );
    } catch (e) {
      if (e is FormatException) rethrow;
      if (e.toString().contains('无法解码图片')) {
        throw const FormatException('无法解码图片');
      }
      rethrow;
    }
  }

  @override
  Future<ProcessedImage> editImage({
    required Uint8List bytes,
    int rotationDeltaDeg = 0,
    double cropLeft = 0,
    double cropTop = 0,
    double cropRight = 1,
    double cropBottom = 1,
    double gamma = 1.0,
  }) async {
    final q = jpegQuality;
    final map = await Isolate.run<Map<String, Object>>(() {
      return _editImageSync({
        'bytes': bytes,
        'rotationDelta': rotationDeltaDeg,
        'left': cropLeft,
        'top': cropTop,
        'right': cropRight,
        'bottom': cropBottom,
        'gamma': gamma,
        'quality': q,
      });
    });
    return ProcessedImage(
      bytes: map['bytes'] as Uint8List,
      width: map['width'] as int,
      height: map['height'] as int,
      rotationDeg: map['rotationDeg'] as int,
      gamma: map['gamma'] as double,
    );
  }
}

Map<String, Object> _editImageSync(Map<String, Object?> args) {
  final bytes = args['bytes'] as Uint8List;
  final rotationDelta = args['rotationDelta'] as int;
  final left = args['left'] as double;
  final top = args['top'] as double;
  final right = args['right'] as double;
  final bottom = args['bottom'] as double;
  final gamma = args['gamma'] as double;
  final quality = args['quality'] as int;

  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) {
    throw const FormatException('无法解码图片');
  }
  var image = decoded;
  if (decoded.exif.imageIfd.hasOrientation && decoded.exif.imageIfd.orientation != 1) {
    image = img.bakeOrientation(decoded);
  }
  final normalized = ((rotationDelta % 360) + 360) % 360;
  if (normalized == 90) {
    image = img.copyRotate(image, angle: 90);
  } else if (normalized == 180) {
    image = img.copyRotate(image, angle: 180);
  } else if (normalized == 270) {
    image = img.copyRotate(image, angle: 270);
  }
  final w = image.width;
  final h = image.height;
  final l = (left.clamp(0.0, 1.0) * w).round().clamp(0, w - 1);
  final t = (top.clamp(0.0, 1.0) * h).round().clamp(0, h - 1);
  var r = (right.clamp(0.0, 1.0) * w).round().clamp(l + 1, w);
  var b = (bottom.clamp(0.0, 1.0) * h).round().clamp(t + 1, h);
  if (r <= l) r = math.min(w, l + 1);
  if (b <= t) b = math.min(h, t + 1);
  if (l > 0 || t > 0 || r < w || b < h) {
    image = img.copyCrop(image, x: l, y: t, width: r - l, height: b - t);
  }
  if ((gamma - 1.0).abs() > 0.0001) {
    _applyGammaInPlace(image, gamma);
  }
  final out = Uint8List.fromList(img.encodeJpg(image, quality: quality));
  return {
    'bytes': out,
    'width': image.width,
    'height': image.height,
    'rotationDeg': normalized,
    'gamma': gamma,
  };
}

Map<String, Object> _processImageSync(Map<String, Object?> args) {
  final bytes = args['bytes'] as Uint8List;
  final forcedRotationDeg = args['rotation'] as int?;
  final marginRatio = args['margin'] as double;
  final gamma = args['gamma'] as double;
  final quality = args['quality'] as int;
  final cropRawRaw = args['crop'] as List?;
  final cropRaw = cropRawRaw?.map((e) => (e as num).toDouble()).toList();

  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) {
    throw const FormatException('无法解码图片');
  }
  var image = decoded;
  // 仅当 EXIF 方向不是 1 时才烘焙，避免无谓的整图复制（12MP 图片每份约 48MB）
  if (decoded.exif.imageIfd.hasOrientation && decoded.exif.imageIfd.orientation != 1) {
    image = img.bakeOrientation(decoded);
  }
  // 在原始正向图上估计“整体照里有几本书”（用于套装实际册数），
  // 与后续旋转无关，避免把原始照片网格转歪导致计数失败。
  final bookCount = _countBooksHint(image);
  const detector = HeuristicOrientationDetector();
  final rotation = forcedRotationDeg ?? detector.detectRotationDeg(image);
  final normalized = ((rotation % 360) + 360) % 360;
  if (normalized == 90) {
    image = img.copyRotate(image, angle: 90);
  } else if (normalized == 180) {
    image = img.copyRotate(image, angle: 180);
  } else if (normalized == 270) {
    image = img.copyRotate(image, angle: 270);
  }

  final multiBox = _detectMultiBookBox(image);
  final multiBook = multiBox != null;
  if (cropRaw != null) {
    image = _applyPlannedCrop(image, _transformCropToRotated(cropRaw, normalized));
  } else {
    image = _cropToContent(image, marginRatio, multiBox: multiBox);
  }
  _applyGammaInPlace(image, gamma);
  final out = Uint8List.fromList(img.encodeJpg(image, quality: quality));
  return {
    'bytes': out,
    'width': image.width,
    'height': image.height,
    'rotationDeg': normalized,
    'gamma': gamma,
    'multiBook': multiBook,
    'bookCount': bookCount ?? -1,
  };
}

List<double> _transformCropToRotated(List<double> crop, int rotationDeg) {
  final x1 = crop[0].clamp(0.0, 1.0);
  final y1 = crop[1].clamp(0.0, 1.0);
  final x2 = crop[2].clamp(0.0, 1.0);
  final y2 = crop[3].clamp(0.0, 1.0);
  final lx = math.min(x1, x2);
  final rx = math.max(x1, x2);
  final ty = math.min(y1, y2);
  final by = math.max(y1, y2);
  switch (rotationDeg) {
    case 90:
      return [1 - by, lx, 1 - ty, rx];
    case 180:
      return [1 - rx, 1 - by, 1 - lx, 1 - ty];
    case 270:
      return [ty, 1 - rx, by, 1 - lx];
    default:
      return [lx, ty, rx, by];
  }
}

img.Image _applyPlannedCrop(img.Image image, List<double> crop) {
  final w = image.width;
  final h = image.height;
  var x1 = (crop[0] * w).round().clamp(0, math.max(0, w - 1)).toInt();
  var y1 = (crop[1] * h).round().clamp(0, math.max(0, h - 1)).toInt();
  var x2 = (crop[2] * w).round().clamp(0, w).toInt();
  var y2 = (crop[3] * h).round().clamp(0, h).toInt();
  if (x2 <= x1) x2 = math.min(w, x1 + 1);
  if (y2 <= y1) y2 = math.min(h, y1 + 1);
  if (x1 == 0 && y1 == 0 && x2 == w && y2 == h) return image;
  return img.copyCrop(image, x: x1, y: y1, width: x2 - x1, height: y2 - y1);
}

int? _countBooksHint(img.Image input) {
  if (input.width < 40 || input.height < 40) return null;
  final maxDim = math.max(input.width, input.height);
  final scale = math.min(1.0, 280 / maxDim);
  final sw = math.max(60, (input.width * scale).round());
  final sh = math.max(60, (input.height * scale).round());
  var small = (scale < 1.0 || input.width != sw || input.height != sh)
      ? img.copyResize(input, width: sw, height: sh, interpolation: img.Interpolation.average)
      : input;
  try {
    small = img.gaussianBlur(small, radius: 1);
  } catch (_) {}
  final w = small.width;
  final h = small.height;
  if (w < 30 || h < 30) return null;
  final r = Float32List(w * h);
  final g = Float32List(w * h);
  final b = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = small.getPixel(x, y);
      final i = y * w + x;
      r[i] = p.r.toDouble();
      g[i] = p.g.toDouble();
      b[i] = p.b.toDouble();
    }
  }
  // dx: horizontal color difference between (x,y) and (x+1,y); dy: vertical difference.
  final dx = Float32List(h * (w - 1));
  final dy = Float32List((h - 1) * w);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    final drow = y * (w - 1);
    for (var x = 0; x < w - 1; x++) {
      final i = row + x;
      dx[drow + x] =
          ((r[i + 1] - r[i]).abs() + (g[i + 1] - g[i]).abs() + (b[i + 1] - b[i]).abs()) / 255.0;
    }
  }
  for (var y = 0; y < h - 1; y++) {
    final row = y * w;
    final nrow = (y + 1) * w;
    final drow = y * w;
    for (var x = 0; x < w; x++) {
      dy[drow + x] =
          ((r[nrow + x] - r[row + x]).abs() + (g[nrow + x] - g[row + x]).abs() + (b[nrow + x] - b[row + x]).abs()) / 255.0;
    }
  }
  final p80y = _percentile(dy, 0.80);
  final thrY = math.max(p80y, 0.08);
  final rowProfile = Float64List(h - 1);
  for (var y = 0; y < h - 1; y++) {
    var c = 0;
    final base = y * w;
    for (var x = 0; x < w; x++) {
      if (dy[base + x] > thrY) c++;
    }
    rowProfile[y] = c / w;
  }
  final ry = _smoothSame(rowProfile, 5);
  // 书排成 1~2 行：只在中间区域找最强的横向分隔线。
  final seams = <int>[];
  final lo = (h * 0.25).round();
  final hi = (h * 0.75).round();
  if (hi > lo) {
    var bestY = lo;
    var bestV = ry[lo];
    for (var y = lo; y < hi; y++) {
      if (ry[y] > bestV) {
        bestV = ry[y];
        bestY = y;
      }
    }
    if (bestV >= 0.44) seams.add(bestY);
  }
  final bounds = <int>[0, ...seams, h];
  var total = 0;
  var gotRows = 0;
  final p75x = _percentile(dx, 0.75);
  for (var ri = 0; ri < bounds.length - 1; ri++) {
    final y0 = bounds[ri];
    final y1 = bounds[ri + 1];
    final rh = y1 - y0;
    if (rh < h * 0.18) continue;
    final ww = w - 1;
    if (ww < 10) continue;
    final bx = Uint8List(rh * ww);
    final thrX = math.max(p75x, 0.07);
    for (var yy = 0; yy < rh; yy++) {
      final base = (y0 + yy) * ww;
      final outBase = yy * ww;
      for (var x = 0; x < ww; x++) {
        if (dx[base + x] > thrX) bx[outBase + x] = 1;
      }
    }
    // Hough-style max continuity over small slopes.
    final bestLine = Float64List(ww);
    for (var si = 0; si <= 12; si++) {
      final slope = -0.12 + si * 0.02;
      final colSum = Int32List(ww);
      for (var yy = 0; yy < rh; yy++) {
        final off = (slope * (yy - rh / 2)).round();
        final rowBase = yy * ww;
        if (off >= 0) {
          if (off < ww) {
            for (var x = 0; x < ww - off; x++) {
              if (bx[rowBase + x + off] == 1) colSum[x]++;
            }
          }
        } else {
          final a = -off;
          if (a < ww) {
            for (var x = a; x < ww; x++) {
              if (bx[rowBase + x - a] == 1) colSum[x]++;
            }
          }
        }
      }
      for (var x = 0; x < ww; x++) {
        final v = colSum[x] / rh;
        if (v > bestLine[x]) bestLine[x] = v;
      }
    }
    final rProf = _smoothSame(bestLine, 5);
    // candidate peaks
    final rawCand = <List<double>>[]; // [xNorm, strength, prominence]
    for (var x = 2; x < ww - 2; x++) {
      if (rProf[x] >= rProf[x - 1] && rProf[x] >= rProf[x + 1] && rProf[x] >= 0.36) {
        final prom = _prominence(rProf, x);
        if (prom >= 0.15) rawCand.add([x / (ww - 1), rProf[x], prom]);
      }
    }
    rawCand.sort((a, b) => b[2].compareTo(a[2]));
    final dedup = <List<double>>[];
    for (final c in rawCand) {
      if (dedup.every((s) => (s[0] - c[0]).abs() > 0.035)) dedup.add(c);
    }
    dedup.sort((a, b) => a[0].compareTo(b[0]));
    final sel = <List<double>>[];
    for (var ci = 0; ci < dedup.length; ci++) {
      final c = dedup[ci];
      final isOuter = ci == 0 || ci == dedup.length - 1;
      // 行首/行尾边界允许稍弱的峰值（书本边缘）；内部封面图案线要求更明显。
      if (isOuter || c[2] >= 0.24) sel.add(c);
    }
    final best = _bestBookSequence(sel);
    if (best == null) continue;
    final books = best.length - 1;
    if (books > 0) {
      total += books;
      gotRows++;
    }
  }
  if (gotRows == 0 || total <= 0 || total > 100) return null;
  return total;
}

double _percentile(Float32List values, double p) {
  if (values.isEmpty) return 0;
  final copy = Float32List.fromList(values);
  // simple sort
  final list = List<double>.from(copy)..sort();
  final idx = ((list.length - 1) * p).round().clamp(0, list.length - 1);
  return list[idx];
}

Float64List _smoothSame(Float64List v, int k) {
  final n = v.length;
  final out = Float64List(n);
  final half = k ~/ 2;
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (var j = i - half; j <= i + half; j++) {
      if (j >= 0 && j < n) s += v[j];
    }
    out[i] = s / k;
  }
  return out;
}

double _prominence(Float64List r, int idx) {
  final h = r[idx];
  var lmin = h;
  var i = idx - 1;
  while (i >= 0) {
    if (r[i] > h) break;
    if (r[i] < lmin) lmin = r[i];
    i--;
  }
  var rmin = h;
  i = idx + 1;
  while (i < r.length) {
    if (r[i] > h) break;
    if (r[i] < rmin) rmin = r[i];
    i++;
  }
  return h - math.max(lmin, rmin);
}

List<List<double>>? _bestBookSequence(List<List<double>> sel, {double wDev = 12.0}) {
  final n = sel.length;
  List<List<double>>? best;
  var bestScore = double.negativeInfinity;
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      final x0 = sel[i][0];
      final x1 = sel[j][0];
      final step = x1 - x0;
      if (step < 0.11 || step > 0.55) continue;
      final seq = <List<double>>[
        [x0, sel[i][1], sel[i][2]],
        [x1, sel[j][1], sel[j][2]],
      ];
      var k = 1;
      while (true) {
        final pred = x0 - k * step;
        if (pred < -0.05) break;
        List<double>? near;
        var bestD = 0.035;
        for (final s in sel) {
          final d = (s[0] - pred).abs();
          if (d <= bestD) {
            bestD = d;
            near = s;
          }
        }
        if (near == null) break;
        seq.add(near);
        k++;
      }
      k = 2;
      while (true) {
        final pred = x0 + k * step;
        if (pred > 1.05) break;
        List<double>? near;
        var bestD = 0.035;
        for (final s in sel) {
          final d = (s[0] - pred).abs();
          if (d <= bestD) {
            bestD = d;
            near = s;
          }
        }
        if (near == null) break;
        seq.add(near);
        k++;
      }
      seq.sort((a, b) => a[0].compareTo(b[0]));
      final unique = <List<double>>[];
      for (final q in seq) {
        if (unique.isNotEmpty && (unique.last[0] - q[0]).abs() < 0.0005) {
          if (q[2] > unique.last[2]) unique[unique.length - 1] = q;
        } else {
          unique.add(q);
        }
      }
      if (unique.length < 2) continue;
      final gaps = <double>[];
      for (var t = 0; t < unique.length - 1; t++) {
        gaps.add(unique[t + 1][0] - unique[t][0]);
      }
      final minGap = gaps.reduce(math.min);
      if (minGap < 0.11) continue;
      final meanGap = gaps.reduce((a, b) => a + b) / gaps.length;
      if (minGap < 0.72 * meanGap || gaps.reduce(math.max) > 1.35 * meanGap) continue;
      final dev = gaps.map((g) => (g - meanGap).abs()).reduce((a, b) => a + b) / gaps.length;
      final span = unique.last[0] - unique.first[0];
      if (span < 0.45) continue;
      final sumP = unique.map((q) => q[2]).reduce((a, b) => a + b);
      final sumS = unique.map((q) => q[1]).reduce((a, b) => a + b);
      final score = sumP + 0.5 * sumS - wDev * dev;
      if (score > bestScore) {
        bestScore = score;
        best = unique;
      }
    }
  }
  return best;
}

void _applyGammaInPlace(img.Image image, double gamma) {
  if ((gamma - 1.0).abs() < 0.0001) return;
  final exponent = 1 / gamma;
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    lut[i] = math.min(255, (255 * math.pow(i / 255, exponent) + 0.5).floor());
  }
  for (final p in image) {
    p.r = lut[p.r.toInt().clamp(0, 255)];
    p.g = lut[p.g.toInt().clamp(0, 255)];
    p.b = lut[p.b.toInt().clamp(0, 255)];
  }
}

/// 检测“套装整体照 / 多本书合影”：用于标记一套书的起始。
///
/// 实测多书整体照有两类形态（横版拍摄）：
/// 1) 几本书挨着/叠着铺在一起，连通成一块边界不规则的大区域（外接框几乎占满高度、填充度低）；
/// 2) 多本书分开摆放，形成 ≥2 个边界清楚、填充度高的书本块。
/// 单本书封面是填充度高的一块，内页只有 1 块或块高度不足，均不命中。
List<double>? _detectMultiBookBox(img.Image input) {
  if (input.width < 16 || input.height < 16) return null;
  // 竖拍的图先转回横向（90°）再做整体照检测，保证检测与拍摄/旋转方向无关
  final rotatedBack = input.height > input.width;
  final image = rotatedBack ? img.copyRotate(input, angle: 90) : input;
  final w = image.width;
  final h = image.height;
  final scale = math.min(1.0, 160 / math.max(w, h));
  final sw = math.max(8, (w * scale).round());
  final sh = math.max(8, (h * scale).round());
  final small = scale < 1.0 ? img.copyResize(image, width: sw, height: sh, interpolation: img.Interpolation.average) : image;
  final borderColors = <int, int>{};
  void addBorder(int x, int y) {
    final p = small.getPixel(x, y);
    final key = ((p.r.toInt() >> 3) << 10) | ((p.g.toInt() >> 3) << 5) | (p.b.toInt() >> 3);
    borderColors[key] = (borderColors[key] ?? 0) + 1;
  }
  for (var x = 0; x < sw; x += 2) {
    addBorder(x, 0);
    addBorder(x, sh - 1);
  }
  for (var y = 0; y < sh; y += 2) {
    addBorder(0, y);
    addBorder(sw - 1, y);
  }
  final sortedKeys = borderColors.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final topColors = sortedKeys.take(16).map((e) {
    final k = e.key;
    return [((k >> 10) & 31) << 3, ((k >> 5) & 31) << 3, (k & 31) << 3];
  }).toList();
  final mask = Uint8List(sw * sh);
  var contentCount = 0;
  for (var y = 0; y < sh; y++) {
    for (var x = 0; x < sw; x++) {
      final p = small.getPixel(x, y);
      final pr = p.r.toInt(), pg = p.g.toInt(), pb = p.b.toInt();
      var isBackground = false;
      for (final c in topColors) {
        final diff = ((pr - c[0]).abs() + (pg - c[1]).abs() + (pb - c[2]).abs()) / 3;
        if (diff <= 30) {
          isBackground = true;
          break;
        }
      }
      final lum = (pr * 299 + pg * 587 + pb * 114) / 1000;
      final edgeBand = x < sw * 0.12 || x > sw * 0.88 || y < sh * 0.12 || y > sh * 0.88;
      if (!isBackground && !(edgeBand && lum < 70)) {
        mask[y * sw + x] = 1;
        contentCount += 1;
      }
    }
  }
  if (contentCount < sw * sh * 0.12) return null;
  final visited = Uint8List(sw * sh);
  final minArea = (sw * sh * 0.03).round();
  final queue = <int>[];
  var compactBooks = 0;
  var mergedBlob = false;
  final bookComps = <List<int>>[];
  final smallBooks = <List<int>>[];
  for (var start = 0; start < mask.length; start++) {
    if (mask[start] != 1 || visited[start] == 1) continue;
    queue..clear()..add(start);
    visited[start] = 1;
    var area = 0;
    var minX = sw, maxX = 0, minY = sh, maxY = 0;
    while (queue.isNotEmpty) {
      final idx = queue.removeLast();
      area += 1;
      final x = idx % sw;
      final y = idx ~/ sw;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (x > 0 && mask[idx - 1] == 1 && visited[idx - 1] == 0) {
        visited[idx - 1] = 1;
        queue.add(idx - 1);
      }
      if (x < sw - 1 && mask[idx + 1] == 1 && visited[idx + 1] == 0) {
        visited[idx + 1] = 1;
        queue.add(idx + 1);
      }
      if (y > 0 && mask[idx - sw] == 1 && visited[idx - sw] == 0) {
        visited[idx - sw] = 1;
        queue.add(idx - sw);
      }
      if (y < sh - 1 && mask[idx + sw] == 1 && visited[idx + sw] == 0) {
        visited[idx + sw] = 1;
        queue.add(idx + sw);
      }
    }
    final bw = maxX - minX + 1;
    final bh = maxY - minY + 1;
    if (area >= sw * sh * 0.008 && bw >= sw * 0.08 && bh >= sh * 0.08) {
      smallBooks.add([area, minX, minY, maxX, maxY]);
    }
    if (area < minArea) continue;
    if (bw < sw * 0.15 || bh < sh * 0.15) continue;
    final areaRatio = area / (sw * sh);
    final fill = area / (bw * bh);
    // 形态 2：多本分开的书 → 至少 2 个高填充度的书本块
    if (fill >= 0.5) compactBooks += 1;
    // 形态 1：几本书连成一块、边界不规则（填充度低），横向较宽
    final bwF = bw / sw;
    final bhF = bh / sh;
    final maxF = math.max(bwF, bhF);
    final minF = math.min(bwF, bhF);
    final isMerged = areaRatio >= 0.08 &&
        areaRatio <= 0.45 &&
        fill <= 0.42 &&
        maxF >= 0.65 &&
        minF >= 0.50;
    if (isMerged) mergedBlob = true;
    if (isMerged || fill >= 0.35) {
      bookComps.add([area, minX, minY, maxX, maxY]);
    }
  }
  final isMulti = mergedBlob || compactBooks >= 2;
  if (!isMulti) return null;
  // 整体照的内容框：书本级块 + 体量较大的小书块（避免把角落的零碎杂物算进去）
  var maxBig = 0;
  for (final c in bookComps) {
    if (c[0] > maxBig) maxBig = c[0];
  }
  final allBooks = <List<int>>[
    ...bookComps,
    ...smallBooks.where((c) => maxBig > 0 && c[0] >= maxBig * 0.06),
  ];
  if (allBooks.isEmpty) return null;
  var x0 = sw, y0 = sh, x1 = 0, y1 = 0;
  for (final c in allBooks) {
    if (c[1] < x0) x0 = c[1];
    if (c[2] < y0) y0 = c[2];
    if (c[3] > x1) x1 = c[3];
    if (c[4] > y1) y1 = c[4];
  }
  final u0 = x0 / sw, v0 = y0 / sh, u1 = (x1 + 1) / sw, v1 = (y1 + 1) / sh;
  if (!rotatedBack) return [u0, v0, u1, v1];
  // 90°顺时针旋转回来：x' = v, y' = 1 - u
  return [v0, 1 - u1, v1, 1 - u0];
}


img.Image _cropToContent(img.Image image, double marginRatio, {List<double>? multiBox}) {
  final w = image.width;
  final h = image.height;
  if (w < 8 || h < 8) return image;

  final scale = math.min(1.0, 180 / math.max(w, h));
  final sw = math.max(16, (w * scale).round());
  final sh = math.max(16, (h * scale).round());
  final small = scale < 1.0 ? img.copyResize(image, width: sw, height: sh, interpolation: img.Interpolation.average) : image;

  // 取缩略图 RGB（3x3 轻微模糊降噪），按 3bit/通道量化成 512 个颜色桶
  final rArr = Uint8List(sw * sh);
  final gArr = Uint8List(sw * sh);
  final bArr = Uint8List(sw * sh);
  for (var y = 0; y < sh; y++) {
    for (var x = 0; x < sw; x++) {
      var sr = 0, sg = 0, sb = 0, n = 0;
      for (var dy = -1; dy <= 1; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= sh) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final nx = x + dx;
          if (nx < 0 || nx >= sw) continue;
          final p = small.getPixel(nx, ny);
          sr += p.r.toInt();
          sg += p.g.toInt();
          sb += p.b.toInt();
          n += 1;
        }
      }
      final idx = y * sw + x;
      rArr[idx] = sr ~/ n;
      gArr[idx] = sg ~/ n;
      bArr[idx] = sb ~/ n;
    }
  }
  final bucket = Uint8List(sw * sh);
  for (var i = 0; i < bucket.length; i++) {
    bucket[i] = ((rArr[i] >> 5) << 6) | ((gArr[i] >> 5) << 3) | (bArr[i] >> 5);
  }

  final dark = Uint8List(sw * sh);
  var lumSum = 0.0;
  var satSum = 0.0;
  var whiteCount = 0;
  for (var y = 0; y < sh; y++) {
    for (var x = 0; x < sw; x++) {
      final i = y * sw + x;
      final r = rArr[i], g = gArr[i], b = bArr[i];
      final mx = math.max(r, math.max(g, b));
      final mn = math.min(r, math.min(g, b));
      final lum = (r * 299 + g * 587 + b * 114) / 1000;
      final sat = mx == 0 ? 0.0 : (mx - mn) / mx;
      // 边缘一圈里的深黑色区域通常是桌面/阴影/别的物体，不算书本主体
      if (lum < 70 && (x < sw * 0.12 || x > sw * 0.88 || y < sh * 0.12 || y > sh * 0.88)) dark[i] = 1;
      if (sat < 0.15 && lum > 153) whiteCount++;
      lumSum += lum;
      satSum += sat;
    }
  }
  final nPix = bucket.length;
  final meanLum = lumSum / nPix / 255;
  final meanSat = satSum / nPix;
  final whiteFrac = whiteCount / nPix;
  final innerLike = meanLum > 0.5 && whiteFrac >= 0.30 && meanSat <= 0.28;

  List<int>? computeBox(double ellipse) {
    final centerCounts = List<double>.filled(512, 0.5);
    final borderCounts = List<double>.filled(512, 0.5);
    var centerTotal = 0.0;
    var borderTotal = 0.0;
    final cx = sw / 2;
    final cy = sh / 2;
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        final b = bucket[y * sw + x];
        final ex = (x - cx) / (sw * ellipse);
        final ey = (y - cy) / (sh * ellipse);
        if (ex * ex + ey * ey <= 1.0) {
          centerCounts[b] += 1;
          centerTotal += 1;
        }
        if (x < sw * 0.08 || x > sw * 0.92 || y < sh * 0.08 || y > sh * 0.92) {
          borderCounts[b] += 1;
          borderTotal += 1;
        }
      }
    }
    centerTotal += 0.5 * 512;
    borderTotal += 0.5 * 512;
    final logRatio = List<double>.filled(512, 0);
    for (var i = 0; i < 512; i++) {
      logRatio[i] = math.log((centerCounts[i] / centerTotal) / (borderCounts[i] / borderTotal));
    }
    const fgThreshold = 0.0;
    final fg = Uint8List(sw * sh);
    for (var i = 0; i < fg.length; i++) {
      if (logRatio[bucket[i]] > fgThreshold && dark[i] == 0) fg[i] = 1;
    }
    final vis = Uint8List(sw * sh);
    final queue = <int>[];
    final comps = <List<int>>[];
    for (var start = 0; start < fg.length; start++) {
      if (fg[start] != 1 || vis[start] == 1) continue;
      queue..clear()..add(start);
      vis[start] = 1;
      var area = 0;
      var minX = sw, maxX = 0, minY = sh, maxY = 0;
      while (queue.isNotEmpty) {
        final idx = queue.removeLast();
        area += 1;
        final x = idx % sw;
        final y = idx ~/ sw;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (x > 0 && fg[idx - 1] == 1 && vis[idx - 1] == 0) {
          vis[idx - 1] = 1;
          queue.add(idx - 1);
        }
        if (x < sw - 1 && fg[idx + 1] == 1 && vis[idx + 1] == 0) {
          vis[idx + 1] = 1;
          queue.add(idx + 1);
        }
        if (y > 0 && fg[idx - sw] == 1 && vis[idx - sw] == 0) {
          vis[idx - sw] = 1;
          queue.add(idx - sw);
        }
        if (y < sh - 1 && fg[idx + sw] == 1 && vis[idx + sw] == 0) {
          vis[idx + sw] = 1;
          queue.add(idx + sw);
        }
      }
      comps.add([area, minX, minY, maxX, maxY]);
    }
    if (comps.isEmpty) return null;
    comps.sort((a, b) => b[0].compareTo(a[0]));
    final mainArea = comps.first[0];
    var minX = sw, maxX = 0, minY = sh, maxY = 0;
    for (final c in comps) {
      if (c[0] < mainArea * 0.08) continue;
      if (c[1] < minX) minX = c[1];
      if (c[2] < minY) minY = c[2];
      if (c[3] > maxX) maxX = c[3];
      if (c[4] > maxY) maxY = c[4];
    }
    return [minX, minY, maxX, maxY];
  }

  Uint8List buildFg(double ellipse) {
    final centerCounts = List<double>.filled(512, 0.5);
    final borderCounts = List<double>.filled(512, 0.5);
    var centerTotal = 0.0;
    var borderTotal = 0.0;
    final cx = sw / 2;
    final cy = sh / 2;
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        final b = bucket[y * sw + x];
        final ex = (x - cx) / (sw * ellipse);
        final ey = (y - cy) / (sh * ellipse);
        if (ex * ex + ey * ey <= 1.0) {
          centerCounts[b] += 1;
          centerTotal += 1;
        }
        if (x < sw * 0.08 || x > sw * 0.92 || y < sh * 0.08 || y > sh * 0.92) {
          borderCounts[b] += 1;
          borderTotal += 1;
        }
      }
    }
    centerTotal += 0.5 * 512;
    borderTotal += 0.5 * 512;
    final logRatio = List<double>.filled(512, 0);
    for (var i = 0; i < 512; i++) {
      logRatio[i] = math.log((centerCounts[i] / centerTotal) / (borderCounts[i] / borderTotal));
    }
    final fg = Uint8List(sw * sh);
    for (var i = 0; i < fg.length; i++) {
      if (logRatio[bucket[i]] > 0.0 && dark[i] == 0) fg[i] = 1;
    }
    return fg;
  }

  // 套装整体照/多书合影 → 直接用“多书合影检测”找到的书本块并集作为内容框（更贴合书本群）；
  // 单本封面/内页 → 用中心主体颜色模型，并只在检测框异常偏小时用大椭圆重试。
  List<int>? box;
  var usedEllipse = 0.30;
  if (multiBox != null) {
    usedEllipse = 0.48;
    final multiRect = [
      (multiBox[0] * sw).floor().clamp(0, sw - 1),
      (multiBox[1] * sh).floor().clamp(0, sh - 1),
      ((multiBox[2] * sw).ceil() - 1).clamp(0, sw - 1),
      ((multiBox[3] * sh).ceil() - 1).clamp(0, sh - 1),
    ];
    // 多书检测偶尔会把“占满画面的单本书封面”误判为多书，且漏掉贴边的一大块书体；
    // 仅当单书前景框几乎横跨全宽、且明显超出多书框时，改用并集，避免误裁主体。
    final single = computeBox(0.30);
    if (single != null) {
      final singleWidth = single[2] - single[0] + 1;
      final extendsMuch = (multiRect[0] - single[0]) > sw * 0.15 ||
          (single[2] - multiRect[2]) > sw * 0.15 ||
          (multiRect[1] - single[1]) > sh * 0.15 ||
          (single[3] - multiRect[3]) > sh * 0.15;
      if (singleWidth >= sw * 0.90 && extendsMuch) {
        multiRect[0] = math.min(multiRect[0], single[0]);
        multiRect[1] = math.min(multiRect[1], single[1]);
        multiRect[2] = math.max(multiRect[2], single[2]);
        multiRect[3] = math.max(multiRect[3], single[3]);
      }
    }
    box = multiRect;
  } else {
    box = computeBox(0.30);
    if (box != null) {
      final bw0 = box[2] - box[0] + 1;
      final bh0 = box[3] - box[1] + 1;
      final suspicious = bw0 < sw * 0.80 || (sh > sw && bh0 < sh * 0.90);
      if (suspicious) {
        final retry = computeBox(0.48);
        if (retry != null) {
          final retryArea = (retry[2] - retry[0] + 1) * (retry[3] - retry[1] + 1);
          final baseArea = bw0 * bh0;
          if (retryArea > baseArea) {
            box = retry;
            usedEllipse = 0.48;
          }
        }
      }
    }
  }
  if (box == null) return _trimMargins(image, marginRatio);

  var minX = box[0], minY = box[1], maxX = box[2], maxY = box[3];
  // 用主体/背景颜色模型再检查四条边：边上的行/列如果主体像素占比明显偏低，说明那里留了背景空隙，向内收，
  // 让裁剪边缘贴近书本，同时四边留出同一比例的边距；每侧最多收 15%，避免裁到书。
  // 整体照：如果最外一行/列成片是深色（桌面/黑色物体），把这条边收进来（最多 12%）
  if (multiBox != null && maxX > minX && maxY > minY) {
    final maxTrim = math.max(1, (sh * 0.12).round());
    final maxTrimX = math.max(1, (sw * 0.12).round());
    bool rowMostlyDark(int y) {
      var d = 0;
      for (var x = minX; x <= maxX; x++) {
        if (dark[y * sw + x] == 1) d++;
      }
      return d > (maxX - minX + 1) * 0.40;
    }
    bool colMostlyDark(int x) {
      var d = 0;
      for (var y = minY; y <= maxY; y++) {
        if (dark[y * sw + x] == 1) d++;
      }
      return d > (maxY - minY + 1) * 0.40;
    }
    var t = 0;
    while (minY < maxY && t < maxTrim && rowMostlyDark(minY)) {
      minY++;
      t++;
    }
    t = 0;
    while (maxY > minY && t < maxTrim && rowMostlyDark(maxY)) {
      maxY--;
      t++;
    }
    t = 0;
    while (minX < maxX && t < maxTrimX && colMostlyDark(minX)) {
      minX++;
      t++;
    }
    t = 0;
    while (maxX > minX && t < maxTrimX && colMostlyDark(maxX)) {
      maxX--;
      t++;
    }
  }
  final fg = buildFg(usedEllipse);
  // 安全校验：裁剪框必须覆盖绝大部分主体像素（留 3.5% 余量后再统计），
  // 否则说明框偏了/主体被裁掉，直接退回到“整图只留边距”，宁可多留背景也不能把书裁没。
  {
    final padX = (sw * marginRatio).ceil();
    final padY = (sh * marginRatio).ceil();
    final bx0 = math.max(0, minX - padX), by0 = math.max(0, minY - padY);
    final bx1 = math.min(sw - 1, maxX + padX), by1 = math.min(sh - 1, maxY + padY);
    var total = 0;
    var inside = 0;
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        if (fg[y * sw + x] != 1) continue;
        total++;
        if (x >= bx0 && x <= bx1 && y >= by0 && y <= by1) inside++;
      }
    }
    final boxAreaRatio = ((bx1 - bx0 + 1) * (by1 - by0 + 1)) / (sw * sh);
    if (total > 0 && (inside < total * 0.80 || boxAreaRatio < 0.12)) {
      return _trimDarkBorders(_shaveBorders(image));
    }
  }
  if ((multiBox != null || innerLike) && maxX > minX && maxY > minY) {
    final rowCov = List<double>.filled(sh, 0);
    final colCov = List<double>.filled(sw, 0);
    for (var y = minY; y <= maxY; y++) {
      var c = 0;
      for (var x = minX; x <= maxX; x++) {
        if (fg[y * sw + x] == 1) c++;
      }
      rowCov[y] = c / (maxX - minX + 1);
    }
    for (var x = minX; x <= maxX; x++) {
      var c = 0;
      for (var y = minY; y <= maxY; y++) {
        if (fg[y * sw + x] == 1) c++;
      }
      colCov[x] = c / (maxY - minY + 1);
    }
    var maxRow = 0.0;
    for (var y = minY; y <= maxY; y++) {
      if (rowCov[y] > maxRow) maxRow = rowCov[y];
    }
    var maxCol = 0.0;
    for (var x = minX; x <= maxX; x++) {
      if (colCov[x] > maxCol) maxCol = colCov[x];
    }
    final rowThr = maxRow * 0.25;
    final colThr = maxCol * 0.25;
    final rightThr = colThr;
    final maxRowTrim = math.max(1, (sh * 0.15).round());
    final maxColTrim = math.max(1, (sw * 0.15).round());
    var t = 0;
    while (minY < maxY && rowCov[minY] < rowThr && t < maxRowTrim) {
      minY++;
      t++;
    }
    t = 0;
    while (maxY > minY && rowCov[maxY] < rowThr && t < maxRowTrim) {
      maxY--;
      t++;
    }
    t = 0;
    while (minX < maxX && colCov[minX] < colThr && t < maxColTrim) {
      minX++;
      t++;
    }
    t = 0;
    while (maxX > minX && colCov[maxX] < rightThr && t < maxColTrim) {
      maxX--;
      t++;
    }
  }
  // 右侧边界校齐：用右边缘背景色 + 列均匀度 + 主体覆盖率判断每一列是不是背景，
  // 从右向左收掉多余背景，从内容框向右扩展回被漏掉的书本内容（如右侧书页/书角）。
  if (multiBox == null && maxX > minX + 2 && maxY > minY) {
    final fg48 = buildFg(0.48);
    final strip = math.max(2, (sw * 0.03).round());
    var br = 0.0, bgc = 0.0, bb = 0.0;
    var bn = 0;
    for (var x = math.max(0, sw - strip); x < sw; x++) {
      for (var y = minY; y <= maxY; y++) {
        final i = y * sw + x;
        br += rArr[i];
        bgc += gArr[i];
        bb += bArr[i];
        bn++;
      }
    }
    br /= bn;
    bgc /= bn;
    bb /= bn;
    final cols = maxY - minY + 1;
    final colDiff = List<double>.filled(sw, 0);
    final colStd = List<double>.filled(sw, 0);
    final colFg = List<double>.filled(sw, 0);
    for (var x = minX; x < sw; x++) {
      var d = 0.0, lumSum = 0.0, lumSq = 0.0, f = 0;
      for (var y = minY; y <= maxY; y++) {
        final i = y * sw + x;
        final r = rArr[i], g = gArr[i], b = bArr[i];
        d += (((r - br).abs() + (g - bgc).abs() + (b - bb).abs()) / 3);
        final lum = (r * 299 + g * 587 + b * 114) / 1000;
        lumSum += lum;
        lumSq += lum * lum;
        if (fg48[i] == 1) f++;
      }
      colDiff[x] = d / cols;
      final mean = lumSum / cols;
      colStd[x] = math.sqrt(math.max(0.0, lumSq / cols - mean * mean));
      colFg[x] = f / cols;
    }
    bool bgLike(int x) {
      if (x < 0 || x >= sw) return false;
      return colDiff[x] < 18 && colStd[x] < 25 && colFg[x] < 0.35;
    }
    // 只有当最右边缘本身是均匀背景时才向内收，避免把贴边的书本内容当背景裁掉
    final edgeUniform = colStd[sw - 1] < 25;
    final maxAdjust = math.max(1, (sw * 0.20).round());
    var t = 0;
    if (edgeUniform) {
      while (maxX > minX + 2 && t < maxAdjust && bgLike(maxX)) {
        maxX--;
        t++;
      }
    }
    bool contentCol(int x) {
      if (x < 0 || x >= sw) return false;
      return colFg[x] >= 0.60 || colDiff[x] >= 35;
    }
    t = 0;
    while (maxX < sw - 1 && t < maxAdjust) {
      final nx = maxX + 1;
      if (!contentCol(nx)) break;
      maxX = nx;
      t++;
    }
  }
  // 框外紧邻的行/列若是明显彩色书本内容（暖色/红色封面、插图等），把框扩回来，
  // 避免内容框偏小把书体的一部分裁掉；冷蓝色桌面/背景不会被扩展。
  {
    bool contentColorAt(int i) {
      final r = rArr[i], g = gArr[i], b = bArr[i];
      final lum = (r * 299 + g * 587 + b * 114) / 1000;
      return r > g + 20 && r > b + 20 && lum > 25;
    }

    bool rowContent(int y, int x0, int x1) {
      var c = 0;
      var sum = 0.0, sumSq = 0.0;
      final n = x1 - x0 + 1;
      for (var x = x0; x <= x1; x++) {
        final i = y * sw + x;
        if (contentColorAt(i)) c++;
        final l = (rArr[i] * 299 + gArr[i] * 587 + bArr[i] * 114) / 1000;
        sum += l;
        sumSq += l * l;
      }
      final mean = sum / n;
      final std = math.sqrt(math.max(0.0, sumSq / n - mean * mean));
      return c / n > 0.20 && std > 10;
    }

    bool colContent(int x, int y0, int y1) {
      var c = 0;
      var sum = 0.0, sumSq = 0.0;
      final n = y1 - y0 + 1;
      for (var y = y0; y <= y1; y++) {
        final i = y * sw + x;
        if (contentColorAt(i)) c++;
        final l = (rArr[i] * 299 + gArr[i] * 587 + bArr[i] * 114) / 1000;
        sum += l;
        sumSq += l * l;
      }
      final mean = sum / n;
      final std = math.sqrt(math.max(0.0, sumSq / n - mean * mean));
      return c / n > 0.20 && std > 10;
    }

    final maxExtY = math.max(1, (sh * 0.25).round());
    final maxExtX = math.max(1, (sw * 0.25).round());
    var ex = 0;
    while (minY > 0 && ex < maxExtY && rowContent(minY - 1, minX, maxX)) {
      minY--;
      ex++;
    }
    ex = 0;
    while (maxY < sh - 1 && ex < maxExtY && rowContent(maxY + 1, minX, maxX)) {
      maxY++;
      ex++;
    }
    ex = 0;
    while (minX > 0 && ex < maxExtX && colContent(minX - 1, minY, maxY)) {
      minX--;
      ex++;
    }
    ex = 0;
    while (maxX < sw - 1 && ex < maxExtX && colContent(maxX + 1, minY, maxY)) {
      maxX++;
      ex++;
    }
  }
  final bw = maxX - minX + 1;
  final bh = maxY - minY + 1;
  final areaRatio = (bw * bh) / (sw * sh);
  if (areaRatio < 0.03) {
    return _trimMargins(image, marginRatio);
  }
  final fullMinX = (minX / sw * w).floor().clamp(0, w - 1);
  final fullMinY = (minY / sh * h).floor().clamp(0, h - 1);
  final fullMaxX = ((maxX + 1) / sw * w).ceil().clamp(0, w);
  final fullMaxY = ((maxY + 1) / sh * h).ceil().clamp(0, h);
  final pad = (math.min(w, h) * marginRatio).round();
  final x = math.max(0, fullMinX - pad);
  final y = math.max(0, fullMinY - pad);
  final x1 = math.min(w, fullMaxX + pad);
  final y1 = math.min(h, fullMaxY + pad);
  final cw = x1 - x;
  final ch = y1 - y;
  if (cw <= 0 || ch <= 0) return image;
  final cropped = img.copyCrop(image, x: x, y: y, width: cw, height: ch);
  return _trimDarkBorders(_shaveBorders(cropped));
}

/// 收掉画面四边残留的成片纯色背景（蓝色/灰色桌面、白边等）：先缩略到 180px，
/// 以 5x5 均值算局部高频（区分平滑背景与有图案/文字的书本内容），
/// 只裁掉“整行/整列几乎全是低纹理冷色背景”的边，最多每侧 25%。
img.Image _shaveBorders(img.Image image) {
  final w = image.width;
  final h = image.height;
  if (w < 32 || h < 32) return image;
  final scale = math.min(1.0, 180 / math.max(w, h));
  final sw = math.max(16, (w * scale).round());
  final sh = math.max(16, (h * scale).round());
  final small = scale < 1.0 ? img.copyResize(image, width: sw, height: sh, interpolation: img.Interpolation.average) : image;
  final lum = Float64List(sw * sh);
  final rv = Uint8List(sw * sh);
  final gv = Uint8List(sw * sh);
  final bv = Uint8List(sw * sh);
  for (var y = 0; y < sh; y++) {
    for (var x = 0; x < sw; x++) {
      final p = small.getPixel(x, y);
      final r = p.r.toInt(), g = p.g.toInt(), b = p.b.toInt();
      final i = y * sw + x;
      rv[i] = r;
      gv[i] = g;
      bv[i] = b;
      lum[i] = (r * 299 + g * 587 + b * 114) / 1000;
    }
  }
  // 5x5 均值模糊求高频分量
  final blurred = Float64List(sw * sh);
  const rad = 2;
  for (var y = 0; y < sh; y++) {
    for (var x = 0; x < sw; x++) {
      var sum = 0.0;
      var n = 0;
      for (var dy = -rad; dy <= rad; dy++) {
        final ny = (y + dy).clamp(0, sh - 1);
        for (var dx = -rad; dx <= rad; dx++) {
          final nx = (x + dx).clamp(0, sw - 1);
          sum += lum[ny * sw + nx];
          n++;
        }
      }
      blurred[y * sw + x] = sum / n;
    }
  }
  final isBg = Uint8List(sw * sh);
  final isFlat = Uint8List(sw * sh);
  for (var i = 0; i < sw * sh; i++) {
    final r = rv[i], g = gv[i], b = bv[i];
    final mx = math.max(r, math.max(g, b));
    final mn = math.min(r, math.min(g, b));
    final sat = mx == 0 ? 0.0 : (mx - mn) / mx;
    final cool = b - r > 8 && sat > 0.18;
    final gray = lum[i] > 145 && sat < 0.16 && b - r > 8;
    if (cool || gray) isBg[i] = 1;
    if ((lum[i] - blurred[i]).abs() < 5) isFlat[i] = 1;
  }
  // 顶部整条冷灰蓝背景带 + 下方明显变亮的书页/内容：把顶部背景带收掉（如翻开书细节图上方的大片桌面）
  double? topBandCut;
  if (sh >= 36) {
    final y0 = math.max(1, (sh * 0.06).round());
    final y1 = math.max(y0 + 1, (sh * 0.15).round());
    var sumL = 0.0, sumBL = 0.0, sumSat = 0.0;
    var cnt = 0;
    for (var y = y0; y < y1; y++) {
      for (var x = 0; x < sw; x++) {
        final i = y * sw + x;
        final r = rv[i], g = gv[i], b = bv[i];
        final mx = math.max(r, math.max(g, b));
        final mn = math.min(r, math.min(g, b));
        sumL += lum[i];
        sumBL += b - r;
        sumSat += mx == 0 ? 0.0 : (mx - mn) / mx;
        cnt++;
      }
    }
    if (cnt > 0) {
      final meanL = sumL / cnt;
      final meanBL = sumBL / cnt;
      final meanSat = sumSat / cnt;
      if (meanL < 180 && meanBL > 5 && meanSat > 0.08 && meanSat < 0.25) {
        final thr = meanL + 18;
        final limit = math.min(sh - 3, (sh * 0.35).round());
        for (var y = y0; y < limit; y++) {
          var l0 = 0.0, l1 = 0.0, l2 = 0.0;
          for (var x = 0; x < sw; x++) {
            l0 += lum[y * sw + x];
            l1 += lum[(y + 1) * sw + x];
            l2 += lum[(y + 2) * sw + x];
          }
          if (l0 / sw > thr && l1 / sw > thr && l2 / sw > thr) {
            final cut = y / sh;
            if (cut > 0.04 && cut < 0.30) topBandCut = cut;
            break;
          }
        }
      }
    }
  }

  // 另一种常见桌面背景：均匀的偏绿灰白桌面（如绿色桌垫），顶部整条背景带后颜色突变为书本内容
  if (topBandCut == null && sh >= 36) {
    final y0 = math.max(1, (sh * 0.06).round());
    final y1 = math.max(y0 + 1, (sh * 0.15).round());
    var sumR = 0.0, sumG = 0.0, sumB = 0.0, sumL = 0.0, sumSat = 0.0, flatCount = 0;
    var cnt = 0;
    final rowMeans = <double>[];
    for (var y = y0; y < y1; y++) {
      var rowL = 0.0;
      for (var x = 0; x < sw; x++) {
        final i = y * sw + x;
        final r = rv[i], g = gv[i], b = bv[i];
        final mx = math.max(r, math.max(g, b));
        final mn = math.min(r, math.min(g, b));
        sumR += r;
        sumG += g;
        sumB += b;
        sumL += lum[i];
        sumSat += mx == 0 ? 0.0 : (mx - mn) / mx;
        if ((lum[i] - blurred[i]).abs() < 5) flatCount++;
        rowL += lum[i];
        cnt++;
      }
      rowMeans.add(rowL / sw);
    }
    if (cnt > 0) {
      final mr = sumR / cnt, mg = sumG / cnt, mb = sumB / cnt;
      final meanL = sumL / cnt;
      final meanSat = sumSat / cnt;
      final rowMeanAvg = rowMeans.reduce((a, b) => a + b) / rowMeans.length;
      var varSum = 0.0;
      for (final v in rowMeans) {
        varSum += (v - rowMeanAvg) * (v - rowMeanAvg);
      }
      final rowStd = math.sqrt(varSum / rowMeans.length);
      if (meanL > 130 && meanL < 180 && meanSat < 0.12 && mg >= mr - 2 && mg >= mb - 2 && rowStd < 8 && flatCount / cnt > 0.9) {
        final limit = math.min(sh - 3, (sh * 0.35).round());
        for (var y = y0; y < limit; y++) {
          var ok = true;
          for (var k = 0; k < 3; k++) {
            var r0 = 0.0, g0 = 0.0, b0 = 0.0;
            for (var x = 0; x < sw; x++) {
              final i = (y + k) * sw + x;
              r0 += rv[i];
              g0 += gv[i];
              b0 += bv[i];
            }
            final d = ((r0 / sw - mr).abs() + (g0 / sw - mg).abs() + (b0 / sw - mb).abs()) / 3;
            if (d <= 18) {
              ok = false;
              break;
            }
          }
          if (ok) {
            final cut = y / sh;
            if (cut > 0.05 && cut < 0.30) topBandCut = cut;
            break;
          }
        }
      }
    }
  }

  bool lineOk(int idx, bool row, int from, int to) {
    var bgCount = 0, flatCount = 0, neutralCount = 0, n = 0;
    var sum = 0.0, sumSq = 0.0, satSum = 0.0;
    for (var k = from; k <= to; k++) {
      final i = row ? idx * sw + k : k * sw + idx;
      if (isBg[i] == 1) bgCount++;
      if (isFlat[i] == 1) flatCount++;
      final r = rv[i], g = gv[i], b = bv[i];
      final mx = math.max(r, math.max(g, b));
      final mn = math.min(r, math.min(g, b));
      final sat = mx == 0 ? 0.0 : (mx - mn) / mx;
      if (lum[i] > 160 && sat < 0.18 && b - r > 4) neutralCount++;
      satSum += sat;
      final l = lum[i];
      sum += l;
      sumSq += l * l;
      n++;
    }
    if (n == 0) return false;
    final mean = sum / n;
    final std = math.sqrt(math.max(0.0, sumSq / n - mean * mean));
    // 严格冷色/灰白背景带，或宽松一点的浅灰白背景带（用于白桌/灰墙上的竖版书封面）
    if (bgCount / n > 0.97 && flatCount / n > 0.72 && std < 24) return true;
    return neutralCount / n > 0.85 && flatCount / n > 0.6 && std < 35 && satSum / n < 0.18;
  }

  double trimRows(bool fromTop) {
    final lim = (sh * 0.25).round();
    var t = 0;
    while (t < lim) {
      final y = fromTop ? t : sh - 1 - t;
      if (lineOk(y, true, 0, sw - 1)) {
        t++;
      } else {
        break;
      }
    }
    return t / sh;
  }

  double trimCols(bool fromLeft) {
    final lim = (sw * 0.25).round();
    final y0 = (sh * 0.15).round();
    final y1 = sh - 1 - y0;
    var t = 0;
    while (t < lim) {
      final x = fromLeft ? t : sw - 1 - t;
      if (lineOk(x, false, y0, y1)) {
        t++;
      } else {
        break;
      }
    }
    return t / sw;
  }

  var top = trimRows(true);
  if (topBandCut != null && topBandCut > top) {
    top = math.min(topBandCut, 0.30);
  }
  final bottom = trimRows(false);
  final left = trimCols(true);
  final right = trimCols(false);
  // 收边后每侧回退 2% 安全边距：避免把卷角/渐变的书本边缘当成背景削掉，保证主体完整。
  const backoff = 0.02;
  final topKeep = math.max(0.0, top - backoff);
  final bottomKeep = math.max(0.0, bottom - backoff);
  final leftKeep = math.max(0.0, left - backoff);
  final rightKeep = math.max(0.0, right - backoff);
  if (topKeep + bottomKeep < 0.005 && leftKeep + rightKeep < 0.005) return image;
  final x0 = (leftKeep * w).round().clamp(0, w ~/ 3);
  final y0 = (topKeep * h).round().clamp(0, h ~/ 3);
  final x1 = w - (rightKeep * w).round().clamp(0, w ~/ 3);
  final y1 = h - (bottomKeep * h).round().clamp(0, h ~/ 3);
  final cw = x1 - x0;
  final ch = y1 - y0;
  if (cw < 16 || ch < 16) return image;
  return img.copyCrop(image, x: x0, y: y0, width: cw, height: ch);
}

img.Image _trimMargins(img.Image image, double marginRatio) {
  final padX = (image.width * marginRatio).round();
  final padY = (image.height * marginRatio).round();
  final x = padX.clamp(0, image.width ~/ 4);
  final y = padY.clamp(0, image.height ~/ 4);
  final cw = image.width - x * 2;
  final ch = image.height - y * 2;
  if (cw <= 0 || ch <= 0) return image;
  return img.copyCrop(image, x: x, y: y, width: cw, height: ch);
}

/// 裁掉画面边缘成片的黑色/深色阴影带（如照片底部的黑边），按行/列统计深色像素占比判断。
img.Image _trimDarkBorders(img.Image image) {
  final w = image.width;
  final h = image.height;
  if (w < 16 || h < 16) return image;
  final scale = math.min(1.0, 320 / math.max(w, h));
  final sw = math.max(8, (w * scale).round());
  final sh = math.max(8, (h * scale).round());
  final small = scale < 1.0 ? img.copyResize(image, width: sw, height: sh, interpolation: img.Interpolation.average) : image;
  bool isDark(int x, int y) {
    final p = small.getPixel(x, y);
    final r = p.r.toInt(), g = p.g.toInt(), b = p.b.toInt();
    final lum = (r * 299 + g * 587 + b * 114) / 1000;
    final mx = math.max(r, math.max(g, b));
    final mn = math.min(r, math.min(g, b));
    final sat = mx == 0 ? 0.0 : (mx - mn) / mx;
    // 黑色/深灰/深蓝阴影当黑边，但保护饱和的深红色封面等暗色书本内容
    final redBook = sat > 0.5 && r > g + 25 && r > b + 25;
    return lum < 75 && !redBook;
  }
  bool rowDark(int y) {
    var d = 0;
    for (var x = 0; x < sw; x++) {
      if (isDark(x, y)) d++;
    }
    return d > sw * 0.45;
  }
  // 只裁底部成片的黑色/深色阴影带；顶部/左右的深色可能是书本本身，不再裁
  var bottom = sh;
  while (bottom - 1 > sh * 0.7 && rowDark(bottom - 1)) {
    bottom--;
  }
  if (bottom == sh) return image;
  final y1 = (bottom / sh * h).ceil().clamp(1, h);
  if (y1 < h * 0.2) return image;
  return img.copyCrop(image, x: 0, y: 0, width: w, height: y1);
}
