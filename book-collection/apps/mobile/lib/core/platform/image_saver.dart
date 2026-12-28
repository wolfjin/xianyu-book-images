import 'package:flutter/services.dart';

class SaveImagesResult {
  const SaveImagesResult({required this.saved, this.location = '', this.error});
  final int saved;
  final String location;
  final String? error;

  bool get ok => error == null;
}

abstract class ImageSaver {
  Future<String> saveImage({required Uint8List bytes, required String filename});
}

/// 通过 Android MediaStore 把处理后的原图保存到系统相册「书集」目录。
class MethodChannelImageSaver implements ImageSaver {
  static const MethodChannel _channel = MethodChannel('book_collection/media_store');

  @override
  Future<String> saveImage({required Uint8List bytes, required String filename}) async {
    final lower = filename.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : lower.endsWith('.webp')
            ? 'image/webp'
            : 'image/jpeg';
    final result = await _channel.invokeMethod<String>('saveImage', {
      'bytes': bytes,
      'name': filename,
      'mime': mime,
    });
    return result ?? 'Pictures/书集';
  }
}
