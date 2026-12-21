import 'dart:io';
import 'package:flutter/services.dart';

class PlatformActions {
  static const _channel = MethodChannel('book_collection/keep_alive');

  static Future<void> openUrl(String url) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openUrl', {'url': url});
    } catch (_) {}
  }
}
