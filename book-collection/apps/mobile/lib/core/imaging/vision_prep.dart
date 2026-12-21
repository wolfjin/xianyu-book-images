import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class VisionImageInput {
  const VisionImageInput({this.bytes, this.path});
  final Uint8List? bytes;
  final String? path;
}

/// 生成发给视觉模型的压缩 JPEG；withGrid 时叠加 0-1000 坐标网格帮助定位裁剪框。
Future<Uint8List> prepareVisionJpeg(
  Uint8List bytes, {
  int maxSide = 768,
  int quality = 75,
  bool withGrid = false,
}) {
  return Isolate.run(() => _prepareVisionSync(bytes, maxSide, quality, withGrid));
}

Uint8List _prepareVisionSync(Uint8List bytes, int maxSide, int quality, bool withGrid) {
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
  final maxDim = math.max(image.width, image.height);
  if (maxDim > maxSide) {
    if (image.width >= image.height) {
      image = img.copyResize(
        image,
        width: maxSide,
        height: math.max(1, (image.height * maxSide / image.width).round()),
        interpolation: img.Interpolation.average,
      );
    } else {
      image = img.copyResize(
        image,
        height: maxSide,
        width: math.max(1, (image.width * maxSide / image.height).round()),
        interpolation: img.Interpolation.average,
      );
    }
  }
  if (withGrid) {
    _drawGrid(image);
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: quality));
}

void _drawGrid(img.Image image) {
  final w = image.width;
  final h = image.height;
  if (w < 80 || h < 80) return;
  final lineColor = img.ColorRgb8(255, 0, 0);
  for (var i = 1; i < 10; i++) {
    final x = (w * i / 10).round();
    final y = (h * i / 10).round();
    img.drawLine(image, x1: x, y1: 0, x2: x, y2: h - 1, color: lineColor, thickness: i == 5 ? 2 : 1);
    img.drawLine(image, x1: 0, y1: y, x2: w - 1, y2: y, color: lineColor, thickness: i == 5 ? 2 : 1);
  }
  final labelBg = img.ColorRgb8(255, 255, 255);
  final labelColor = img.ColorRgb8(190, 0, 0);
  for (var i = 1; i < 10; i++) {
    final label = '${i * 100}';
    final x = (w * i / 10).round();
    final y = (h * i / 10).round();
    final tx = (x + 2).clamp(0, math.max(0, w - 28)).toInt();
    img.fillRect(image, x1: tx - 1, y1: 1, x2: tx + 27, y2: 16, color: labelBg);
    img.drawString(image, label, font: img.arial14, x: tx, y: 2, color: labelColor);
    final ty = (y + 2).clamp(0, math.max(0, h - 16)).toInt();
    img.fillRect(image, x1: 1, y1: ty - 1, x2: 29, y2: ty + 14, color: labelBg);
    img.drawString(image, label, font: img.arial14, x: 2, y: ty, color: labelColor);
  }
}

/// 把多张已处理图片拼成带 #1..#N 编号的联系表，用于让视觉模型做套装分组/识别封面信息。
Future<Uint8List> buildVisionContactSheet(
  List<VisionImageInput> inputs, {
  int? cols,
  int? tile,
  int labelHeight = 44,
}) {
  final payload = inputs.map((e) => <String, Object?>{'bytes': e.bytes, 'path': e.path}).toList();
  return Isolate.run(() => _buildContactSheetSync(payload, cols, tile, labelHeight));
}

Uint8List _buildContactSheetSync(
  List<Map<String, Object?>> items,
  int? customCols,
  int? customTile,
  int labelHeight,
) {
  final n = items.length;
  if (n == 0) throw ArgumentError('没有图片');
  final cols = customCols ?? (n == 1 ? 1 : (n <= 4 ? 2 : (n <= 9 ? 3 : 6)));
  final tile = customTile ?? (n <= 9 ? 320 : 300);
  final rows = (n + cols - 1) ~/ cols;
  final sheet = img.Image(width: cols * tile, height: rows * (tile + labelHeight));
  img.fill(sheet, color: img.ColorRgb8(30, 30, 30));
  for (var i = 0; i < n; i++) {
    final col = i % cols;
    final row = i ~/ cols;
    final x0 = col * tile;
    final y0 = row * (tile + labelHeight);
    img.fillRect(sheet, x1: x0, y1: y0, x2: x0 + tile - 1, y2: y0 + tile + labelHeight - 1, color: img.ColorRgb8(45, 45, 45));
    img.fillRect(sheet, x1: x0, y1: y0, x2: x0 + tile - 1, y2: y0 + labelHeight - 1, color: img.ColorRgb8(0, 0, 0));
    img.drawString(sheet, '#${i + 1}', font: img.arial24, x: x0 + 8, y: y0 + 8, color: img.ColorRgb8(255, 255, 0));

    final item = items[i];
    Uint8List? data = item['bytes'] as Uint8List?;
    final path = item['path'] as String?;
    if ((data == null || data.isEmpty) && path != null && path.isNotEmpty) {
      try {
        data = File(path).readAsBytesSync();
      } catch (_) {
        data = null;
      }
    }
    if (data == null || data.isEmpty) continue;
    img.Image? photo;
    try {
      photo = img.decodeImage(data);
    } catch (_) {
      photo = null;
    }
    if (photo == null) continue;
    if (photo.exif.imageIfd.hasOrientation && photo.exif.imageIfd.orientation != 1) {
      photo = img.bakeOrientation(photo);
    }
    final maxW = tile - 12;
    final maxH = tile - 12;
    final scale = math.min(maxW / photo.width, maxH / photo.height);
    if (scale < 1.0) {
      photo = img.copyResize(
        photo,
        width: math.max(1, (photo.width * scale).round()),
        height: math.max(1, (photo.height * scale).round()),
        interpolation: img.Interpolation.average,
      );
    }
    final ox = x0 + (tile - photo.width) ~/ 2;
    final oy = y0 + labelHeight + (tile - photo.height) ~/ 2;
    img.compositeImage(sheet, photo, dstX: ox, dstY: oy);
  }
  return Uint8List.fromList(img.encodeJpg(sheet, quality: 85));
}
