import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'api_exception.dart';

abstract class BookCountEstimator {
  Future<int?> estimate({
    required List<String> photoOcrTexts,
    required int fallbackPhotoCount,
  });
}

/// 配置大模型后，根据套内每张图的 OCR 文字（第一张通常是整套书的整体照）
/// 推断这套书实际有几本不同的书；无法判断或失败返回 null，不阻断流程。
class OpenAiCompatibleBookCountEstimator implements BookCountEstimator {
  OpenAiCompatibleBookCountEstimator({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String apiKey;
  final String model;
  final http.Client _client;

  @override
  Future<int?> estimate({
    required List<String> photoOcrTexts,
    required int fallbackPhotoCount,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final key = apiKey.trim();
    final modelName = model.trim();
    if (base.isEmpty || key.isEmpty || modelName.isEmpty) return null;
    if (photoOcrTexts.every((t) => t.trim().isEmpty)) return null;
    final buffer = StringBuffer();
    for (var i = 0; i < photoOcrTexts.length && i < 10; i++) {
      final raw = photoOcrTexts[i].replaceAll(RegExp(r'\s+'), ' ').trim();
      if (raw.isEmpty) continue;
      final label = i == 0 ? '第1张（很可能整套书的整体照，多本书摆在一起）' : '第${i + 1}张';
      final snippet = raw.length > 260 ? raw.substring(0, 260) : raw;
      buffer.writeln('$label：$snippet');
    }
    if (buffer.isEmpty) return null;
    final uri = Uri.parse('$base/chat/completions');
    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $key',
            },
            body: jsonEncode({
              'model': modelName,
              'temperature': 0,
              'messages': [
                {
                  'role': 'system',
                  'content': '你是图书套装册数识别助手。用户拍摄了一套书：第1张通常是整套书的整体照（多本书放在一起），'
                      '后面是单本封面特写、内页细节和 ISBN 图。请根据下面按图片顺序给出的 OCR 文字，判断这套书实际有几本不同的书。'
                      '规则：以图片实际拍到的书为准，不要按网上系列总册数猜；同一本书的封面/内页/ISBN 重复只算一本；内页文字不算新书；'
                      '整体照里能看出几本不同的书就填几本，OCR 文字里出现多个不同书名时按不同分册计数；无法判断时返回 {"count":null}。'
                      '只输出 JSON，不要解释：{"count": 数字}',
                },
                {'role': 'user', 'content': buffer.toString().trim()},
              ],
            }),
          )
          .timeout(const Duration(seconds: 16));
    } on TimeoutException {
      throw ApiException('大模型册数识别超时', code: 'TIMEOUT', statusCode: 408);
    } catch (e) {
      throw ApiException('大模型册数识别连接失败：$e', code: 'NETWORK_ERROR');
    }
    Map<String, dynamic> parsed = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) parsed = decoded;
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final message = parsed['error'] is Map
          ? (parsed['error'] as Map)['message']?.toString()
          : parsed['message']?.toString();
      throw ApiException(
        '大模型册数识别失败：${message ?? 'HTTP ${res.statusCode}'}',
        code: 'AI_ERROR',
        statusCode: res.statusCode,
      );
    }
    final choices = parsed['choices'];
    if (choices is! List || choices.isEmpty) return null;
    var content = '';
    final first = choices.first;
    if (first is Map && first['message'] is Map) {
      content = first['message']['content']?.toString() ?? '';
    }
    content = content.replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceAll(RegExp(r'\s*```$'), '').trim();
    if (content.isEmpty) return null;
    final start = content.indexOf('{');
    final end = content.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(content.substring(start, end + 1));
        if (decoded is Map) {
          final raw = decoded['count'];
          final n = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
          if (n != null && n >= 1 && n <= 100) return n;
        }
      } catch (_) {}
    }
    final digit = RegExp(r'\b(\d{1,3})\b').firstMatch(content);
    final n = digit == null ? null : int.tryParse(digit.group(1)!);
    if (n != null && n >= 1 && n <= 100) return n;
    return null;
  }
}
