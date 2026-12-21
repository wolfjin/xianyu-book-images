import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;

class OrientationTextLine {
  const OrientationTextLine({
    required this.text,
    required this.confidence,
    required this.width,
    required this.height,
    this.angle,
  });

  final String text;
  final double confidence;
  final double width;
  final double height;
  final double? angle;
}

/// 根据 ML Kit 文本行的 angle（顺时针为正，范围 [-180,180]）计算需要顺时针旋转的角度：
/// 例如文字整体顺时针歪了 90°（angle≈90），需要逆时针转 90°（返回 270）。
int? rotationFromLineAngles(Iterable<OrientationTextLine> lines) {
  var totalWeight = 0.0;
  var sinSum = 0.0;
  var cosSum = 0.0;
  for (final line in lines) {
    final angle = line.angle;
    if (angle == null || line.text.trim().isEmpty) continue;
    final weight = line.text.trim().length * (line.confidence <= 0 ? 0.5 : line.confidence);
    final rad = angle * math.pi / 180;
    sinSum += math.sin(rad) * weight;
    cosSum += math.cos(rad) * weight;
    totalWeight += weight;
  }
  if (totalWeight <= 0) return null;
  var deg = math.atan2(sinSum, cosSum) * 180 / math.pi;
  deg = (deg + 360) % 360;
  final rounded = ((deg / 90).round() * 90) % 360;
  return (360 - rounded) % 360;
}

/// 与早期 Python 临时程序一致的“文字横向朝上”打分规则：
/// 横向文本框（宽 > 高*1.2）得分 = 置信度 × 字数 × 2，否则 × 0.2。
double scoreOrientationLines(Iterable<OrientationTextLine> lines) {
  var score = 0.0;
  for (final line in lines) {
    if (line.text.trim().isEmpty) continue;
    final len = line.text.trim().length;
    if (line.width > line.height * 1.2) {
      score += line.confidence * len * 2;
    } else {
      score += line.confidence * len * 0.2;
    }
  }
  return score;
}

abstract class ImageOrientationDetector {
  Future<int?> detect(Uint8List bytes);
}

/// 使用 ML Kit OCR 在 0/90/180/270 四个旋转方向上评分，选出文字横向正立的“正面”。
/// 缩略图 OCR 后临时文件即删除；识别失败返回 null（由处理器回退启发式）。
class MlKitOrientationDetector implements ImageOrientationDetector {
  MlKitOrientationDetector({this.tempDir});
  final Directory? tempDir;
  TextRecognizer? _text;
  int _seq = 0;

  @override
  Future<int?> detect(Uint8List bytes) async {
    Directory? tmp;
    try {
      // 解码/缩略图/四个方向旋转放到后台 Isolate，避免主线程卡顿和大图占内存
      final thumbs = await Isolate.run<List<Uint8List>>(() => _makeThumbnails(bytes));
      if (thumbs.length != 4) return null;
      final base = tempDir ?? Directory.systemTemp;
      tmp = await Directory('${base.path}/book_orientation_${++_seq}_${DateTime.now().microsecondsSinceEpoch}')
          .create(recursive: true);
      _text ??= TextRecognizer(script: TextRecognitionScript.chinese);

      // 1) 优先用 ML Kit 文本行的 angle 直接判断整体旋转角度（只用 1 次 OCR，最快最准）
      final firstFile = File('${tmp.path}/r0.jpg');
      await firstFile.writeAsBytes(thumbs[0]);
      final firstRecognized = await _text!.processImage(InputImage.fromFilePath(firstFile.path));
      final angles = <OrientationTextLine>[];
      for (final block in firstRecognized.blocks) {
        for (final line in block.lines) {
          angles.add(OrientationTextLine(
            text: line.text,
            confidence: line.confidence ?? 0.7,
            width: line.boundingBox.width,
            height: line.boundingBox.height,
            angle: line.angle,
          ));
        }
      }
      const anglesOrder = [0, 90, 180, 270];
      final byAngle = rotationFromLineAngles(angles);
      if (byAngle != null) return byAngle;

      // 2) angle 不可用（如 iOS）时，退回早期 Python 程序的四方向 OCR 打分
      double bestScore = scoreOrientationLines(angles);
      int? bestAngle;
      for (var idx = 1; idx < 4; idx++) {
        final file = File('${tmp.path}/r${anglesOrder[idx]}.jpg');
        await file.writeAsBytes(thumbs[idx]);
        final recognized = await _text!.processImage(InputImage.fromFilePath(file.path));
        final lines = <OrientationTextLine>[];
        for (final block in recognized.blocks) {
          for (final line in block.lines) {
            lines.add(OrientationTextLine(
              text: line.text,
              confidence: line.confidence ?? 0.7,
              width: line.boundingBox.width,
              height: line.boundingBox.height,
              angle: line.angle,
            ));
          }
        }
        final score = scoreOrientationLines(lines);
        if (score > bestScore) {
          bestScore = score;
          bestAngle = anglesOrder[idx];
        }
      }
      return bestAngle;
    } catch (_) {
      return null;
    } finally {
      try {
        await tmp?.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await _text?.close();
  }
}


/// 生成四个方向的最大边 800px 缩略 JPEG（在后台 Isolate 执行）。
List<Uint8List> _makeThumbnails(Uint8List bytes) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
    // 与处理器保持一致：先按 EXIF 方向烘焙，避免预览/检测与最终输出方向错位
    if (decoded != null &&
        decoded.exif.imageIfd.hasOrientation &&
        decoded.exif.imageIfd.orientation != 1) {
      decoded = img.bakeOrientation(decoded);
    }
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) return const [];
  final maxSide = math.max(decoded.width, decoded.height);
  final img.Image small;
  if (maxSide > 800) {
    if (decoded.width >= decoded.height) {
      small = img.copyResize(decoded, width: 800, height: (decoded.height * 800 / maxSide).round());
    } else {
      small = img.copyResize(decoded, width: (decoded.width * 800 / maxSide).round(), height: 800);
    }
  } else {
    small = decoded;
  }
  final out = <Uint8List>[];
  for (final angle in const [0, 90, 180, 270]) {
    final rotated = angle == 0 ? small : img.copyRotate(small, angle: angle);
    out.add(Uint8List.fromList(img.encodeJpg(rotated, quality: 60)));
  }
  return out;
}
