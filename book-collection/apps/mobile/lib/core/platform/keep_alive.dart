import 'dart:io';
import 'package:flutter/services.dart';

/// Android 前台保活：处理/发布期间启动前台服务 + WakeLock，
/// 防止 App 切到后台后被系统冻结，导致图片处理停住。
class KeepAlive {
  static const _channel = MethodChannel('book_collection/keep_alive');

  static Future<void> start({String? text}) async {
    if (!Platform.isAndroid) return;
    try {
      final args = <String, dynamic>{};
      if (text != null) args['text'] = text;
      await _channel.invokeMethod<void>('start', args);
    } catch (_) {}
  }

  static Future<void> update(String text) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('update', {'text': text});
    } catch (_) {}
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
