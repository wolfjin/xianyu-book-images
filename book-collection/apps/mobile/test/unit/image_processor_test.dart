import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:book_collection/core/imaging/image_processor.dart';

Uint8List _png(img.Image image) => Uint8List.fromList(img.encodePng(image));

void main() {
  group('DartImageProcessor', () {
    test('crops book area with uniform margin and keeps JPEG output', () async {
      final im = img.Image(width: 200, height: 200);
      img.fill(im, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(im, x1: 40, y1: 40, x2: 160, y2: 160, color: img.ColorRgb8(20, 20, 20));
      final processor = DartImageProcessor();
      final out = await processor.process(_png(im), forcedRotationDeg: 0);
      expect(out.rotationDeg, 0);
      expect(out.gamma, 1.03);
      expect(out.width, lessThan(200));
      expect(out.width, greaterThan(100));
      expect(out.width, closeTo(134, 8));
      final decoded = img.decodeImage(out.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, out.width);
    });

    test('rotates landscape to portrait when detector says 90', () async {
      final im = img.Image(width: 200, height: 100);
      img.fill(im, color: img.ColorRgb8(240, 240, 240));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 90);
      expect(out.rotationDeg, 90);
      expect(out.height, greaterThan(out.width));
    });

    test('crops book on non-uniform gradient background', () async {
      final im = img.Image(width: 320, height: 240);
      // 渐变木纹背景
      for (var y = 0; y < 240; y++) {
        for (var x = 0; x < 320; x++) {
          im.setPixel(x, y, img.ColorRgb8(150 + (x * 40 ~/ 320), 110 + (y * 30 ~/ 240), 70));
        }
      }
      img.fillRect(im, x1: 60, y1: 30, x2: 260, y2: 215, color: img.ColorRgb8(230, 230, 235));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.width, lessThan(250));
      expect(out.height, lessThan(210));
      expect(out.width, greaterThan(180));
    });

    test('detects multiple books laid side by side as multiBookHint', () async {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(245, 245, 245));
      img.fillRect(im, x1: 20, y1: 40, x2: 110, y2: 160, color: img.ColorRgb8(40, 80, 160));
      img.fillRect(im, x1: 190, y1: 40, x2: 280, y2: 160, color: img.ColorRgb8(180, 60, 60));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.multiBookHint, isTrue);
    });

    test('overlapping books forming one low-fill tall blob are marked multiBookHint', () async {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(245, 245, 245));
      // 十字形不规则大块：外接框 220x150（宽 73%、高 75%），面积约占 21%，填充度约 0.38
      img.fillRect(im, x1: 40, y1: 85, x2: 260, y2: 115, color: img.ColorRgb8(50, 90, 160));
      img.fillRect(im, x1: 130, y1: 30, x2: 180, y2: 180, color: img.ColorRgb8(50, 90, 160));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.multiBookHint, isTrue);
    });

    test('several medium books scattered in frame are marked multiBookHint', () async {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(245, 245, 245));
      img.fillRect(im, x1: 150, y1: 110, x2: 265, y2: 170, color: img.ColorRgb8(50, 90, 160));
      img.fillRect(im, x1: 70, y1: 40, x2: 145, y2: 105, color: img.ColorRgb8(170, 70, 60));
      img.fillRect(im, x1: 200, y1: 40, x2: 255, y2: 100, color: img.ColorRgb8(60, 140, 90));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.multiBookHint, isTrue);
    });

    test('large book plus a partial corner is not marked multiBookHint', () async {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(245, 245, 245));
      // 主体一本大书
      img.fillRect(im, x1: 20, y1: 20, x2: 230, y2: 190, color: img.ColorRgb8(50, 90, 150));
      // 画面边缘只露出另一本书的一小条
      img.fillRect(im, x1: 262, y1: 30, x2: 292, y2: 180, color: img.ColorRgb8(170, 70, 60));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.multiBookHint, isFalse);
    });

    test('single book photo is not marked multiBookHint', () async {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(245, 245, 245));
      img.fillRect(im, x1: 70, y1: 20, x2: 230, y2: 180, color: img.ColorRgb8(60, 120, 90));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.multiBookHint, isFalse);
    });

    test('inner page with two small illustration blocks is not marked multiBookHint', () async {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(245, 245, 245));
      img.fillRect(im, x1: 80, y1: 80, x2: 110, y2: 105, color: img.ColorRgb8(60, 120, 90));
      img.fillRect(im, x1: 190, y1: 80, x2: 220, y2: 105, color: img.ColorRgb8(160, 90, 70));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      expect(out.multiBookHint, isFalse);
    });

    test('fallback keeps original orientation when OCR orientation unavailable', () {
      const detector = HeuristicOrientationDetector();
      final landscape = img.Image(width: 200, height: 100);
      final portrait = img.Image(width: 100, height: 200);
      expect(detector.detectRotationDeg(landscape), 0);
      expect(detector.detectRotationDeg(portrait), 0);
    });

    test('gamma 1.03 mildly brightens image', () async {
      final im = img.Image(width: 40, height: 40);
      img.fill(im, color: img.ColorRgb8(100, 100, 100));
      final out = await DartImageProcessor().process(_png(im), forcedRotationDeg: 0);
      final decoded = img.decodeImage(out.bytes)!;
      var sum = 0;
      for (var y = 0; y < decoded.height; y++) {
        for (var x = 0; x < decoded.width; x++) {
          sum += decoded.getPixel(x, y).r.toInt();
        }
      }
      final avg = sum / (decoded.width * decoded.height);
      expect(avg, greaterThan(100));
    });

    test('editImage rotates, crops normalized region and brightens', () async {
      final im = img.Image(width: 200, height: 100);
      img.fill(im, color: img.ColorRgb8(80, 80, 80));
      final out = await DartImageProcessor().editImage(
        bytes: _png(im),
        rotationDeltaDeg: 90,
        cropLeft: 0,
        cropTop: 0,
        cropRight: 0.5,
        cropBottom: 0.5,
        gamma: 1.5,
      );
      expect(out.rotationDeg, 90);
      expect(out.width, 50);
      expect(out.height, 100);
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.getPixel(10, 10).r, greaterThan(110));
    });

    test('processPlanned rotates then crops normalized box from original orientation', () async {
      final im = img.Image(width: 200, height: 100);
      img.fillRect(im, x1: 0, y1: 0, x2: 99, y2: 49, color: img.ColorRgb8(255, 0, 0));
      img.fillRect(im, x1: 100, y1: 0, x2: 199, y2: 49, color: img.ColorRgb8(0, 255, 0));
      img.fillRect(im, x1: 0, y1: 50, x2: 99, y2: 99, color: img.ColorRgb8(0, 0, 255));
      img.fillRect(im, x1: 100, y1: 50, x2: 199, y2: 99, color: img.ColorRgb8(255, 255, 0));
      final out = await DartImageProcessor().processPlanned(
        _png(im),
        forcedRotationDeg: 90,
        crop: const NormalizedCrop(0, 0, 0.5, 0.5),
      );
      expect(out.rotationDeg, 90);
      expect(out.width, 50);
      expect(out.height, 100);
      final decoded = img.decodeImage(out.bytes)!;
      final p = decoded.getPixel(25, 50);
      expect(p.r, greaterThan(200));
      expect(p.g, lessThan(80));
      expect(p.b, lessThan(80));
    });

    test('throws FormatException on invalid bytes', () async {
      await expectLater(DartImageProcessor().process(Uint8List.fromList([1, 2, 3])), throwsFormatException);
    });
  });
}
