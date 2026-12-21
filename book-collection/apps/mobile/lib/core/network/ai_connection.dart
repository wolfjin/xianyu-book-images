import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'api_exception.dart';

abstract class AiConnectionTester {
  Future<void> testConnection({
    required String baseUrl,
    required String apiKey,
    required String model,
  });
}

/// 用一次最小化的 chat/completions 请求验证 OpenAI 兼容接口是否可用。
class OpenAiCompatibleAiConnectionTester implements AiConnectionTester {
  OpenAiCompatibleAiConnectionTester({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<void> testConnection({
    required String baseUrl,
    required String apiKey,
    required String model,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final key = apiKey.trim();
    final modelName = model.trim();
    if (base.isEmpty || key.isEmpty || modelName.isEmpty) {
      throw ApiException('请先完整填写 API 地址、模型和 API Key', code: 'NOT_CONFIGURED');
    }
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
              'max_tokens': 1,
              'messages': [
                {'role': 'user', 'content': 'ping'}
              ],
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiException('AI 接口请求超时，请检查网络或接口地址', code: 'TIMEOUT', statusCode: 408);
    } catch (e) {
      throw ApiException('AI 接口连接失败：$e', code: 'NETWORK_ERROR');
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
        'AI 接口错误：${message ?? 'HTTP ${res.statusCode}'}',
        code: 'AI_ERROR',
        statusCode: res.statusCode,
      );
    }
    final choices = parsed['choices'];
    if (choices is! List || choices.isEmpty) {
      throw ApiException('AI 接口未返回内容', code: 'AI_ERROR');
    }
  }
}
