import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../domain/isbn.dart';
import '../domain/models.dart';

class IsbnRecognitionResult {
  const IsbnRecognitionResult({this.isbn, this.ocrText = '', this.isIsbnLike = false});
  final String? isbn;
  final String ocrText;
  final bool isIsbnLike;
}

abstract class IsbnRecognizer {
  Future<IsbnRecognitionResult> recognize(PhotoItem photo);
}

/// 本地直接识别：条码优先（ML Kit Barcode），OCR 数字兜底（ML Kit Text）。
/// 失败时返回空 ISBN + OCR 文本，由上层决定是否调用服务端外部查找。
class MlKitIsbnRecognizer implements IsbnRecognizer {
  BarcodeScanner? _scanner;
  TextRecognizer? _textRecognizer;

  @override
  Future<IsbnRecognitionResult> recognize(PhotoItem photo) async {
    final targetPath = photo.processedPath ?? photo.path;
    if (targetPath.isEmpty) {
      return const IsbnRecognitionResult();
    }
    var ocrText = '';
    var barcodeDetected = false;
    try {
      _scanner ??= BarcodeScanner(formats: [BarcodeFormat.ean13, BarcodeFormat.all]);
      // 条码先扫“处理后图 + 原图”两条路径：避免裁剪/压缩导致条码丢失
      final scanPaths = <String>[];
      if (photo.processedPath != null && photo.processedPath!.isNotEmpty) {
        scanPaths.add(photo.processedPath!);
      }
      if (photo.path.isNotEmpty && !scanPaths.contains(photo.path)) {
        scanPaths.add(photo.path);
      }
      for (final p in scanPaths) {
        try {
          final barcodes = await _scanner!.processImage(InputImage.fromFilePath(p));
          if (barcodes.isNotEmpty) barcodeDetected = true;
          for (final barcode in barcodes) {
            final isbn = extractIsbn(barcode.rawValue) ?? extractIsbn(barcode.displayValue);
            if (isbn != null) {
              return IsbnRecognitionResult(
                isbn: isbn,
                ocrText: barcode.rawValue ?? barcode.displayValue ?? '',
                isIsbnLike: true,
              );
            }
          }
        } catch (_) {}
      }
      _textRecognizer ??= TextRecognizer(script: TextRecognitionScript.chinese);
      final ocrPaths = <String>[targetPath];
      if (photo.path.isNotEmpty && photo.path != targetPath) ocrPaths.add(photo.path);
      for (final p in ocrPaths) {
        try {
          final recognized = await _textRecognizer!.processImage(InputImage.fromFilePath(p));
          if (recognized.text.length > ocrText.length) {
            ocrText = recognized.text;
          }
          final isbn = extractIsbn(ocrText);
          if (isbn != null) {
            return IsbnRecognitionResult(isbn: isbn, ocrText: ocrText, isIsbnLike: true);
          }
          if (ocrText.trim().length >= 12) break;
        } catch (_) {
          // 处理后图 OCR 失败时继续尝试原图
        }
      }
      return IsbnRecognitionResult(
        isbn: extractIsbn(ocrText),
        ocrText: ocrText,
        isIsbnLike: barcodeDetected || isIsbnLikeText(ocrText),
      );
    } catch (_) {
      return IsbnRecognitionResult(
        isbn: null,
        ocrText: ocrText,
        isIsbnLike: barcodeDetected || isIsbnLikeText(ocrText),
      );
    }
  }

  Future<void> dispose() async {
    await _scanner?.close();
    await _textRecognizer?.close();
  }
}
