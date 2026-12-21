import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'api_exception.dart';

class GroupingPhotoInfo {
  const GroupingPhotoInfo({
    required this.index,
    required this.name,
    required this.isbn,
    required this.multiBookHint,
    required this.ocrText,
  });

  final int index;
  final String name;
  final String isbn;
  final bool multiBookHint;
  final String ocrText;
}

abstract class GroupingOptimizer {
  Future<List<List<int>>> group(List<GroupingPhotoInfo> photos);
}

/// 客户端直连 OpenAI 兼容接口，用文本 OCR 信息辅助判断套装分组。
class OpenAiCompatibleGroupingOptimizer implements GroupingOptimizer {
  OpenAiCompatibleGroupingOptimizer({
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
  Future<List<List<int>>> group(List<GroupingPhotoInfo> photos) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty || apiKey.trim().isEmpty || model.trim().isEmpty) {
      throw ApiException('请先在「设置 → AI 描述优化」填写接口地址、模型和 API Key', code: 'NOT_CONFIGURED');
    }
    final lines = photos.map((p) {
      final ocr = p.ocrText.replaceAll(RegExp(r'\s+'), ' ').trim();
      return '[${p.index}] 文件名=${p.name} 多书合影=${p.multiBookHint ? '是' : '否'} ISBN=${p.isbn.isEmpty ? '无' : p.isbn} OCR=${ocr.length > 140 ? ocr.substring(0, 140) : ocr}';
    }).join('\n');
    final systemPrompt = '''
你是图书卖家的套装分组助手。用户按拍摄顺序上传了一组照片，拍摄规律是：
- 一套书的第一张通常是“几本书放在一起”的合影（多书合影=是）；
- 后面会拍其中某本书的封面、内页细节；
- 这套书的 ISBN 图通常在该套最后一张（可能没有）；
- 下一套又从“多书合影”开始。
请根据给出的顺序、多书合影标记、ISBN 标记和 OCR 文本，把这批照片分成若干套（每个索引必须且只能出现一次，保持顺序）。
只输出严格 JSON，不要解释、不要 Markdown：{"sets": [[0,1,2], [3,4,5]]}''';
    final userPrompt = '照片列表（共 ${photos.length} 张，索引从 0 开始）：\n$lines';
    http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$base/chat/completions'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${apiKey.trim()}',
            },
            body: jsonEncode({
              'model': model.trim(),
              'temperature': 0.2,
              'messages': [
                {'role': 'system', 'content': systemPrompt},
                {'role': 'user', 'content': userPrompt},
              ],
            }),
          )
          .timeout(const Duration(seconds: 25));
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
      throw ApiException('AI 接口错误：${message ?? 'HTTP ${res.statusCode}'}', code: 'AI_ERROR', statusCode: res.statusCode);
    }
    final choices = parsed['choices'];
    if (choices is! List || choices.isEmpty) throw ApiException('AI 接口未返回内容', code: 'AI_ERROR');
    var content = '';
    final first = choices.first;
    if (first is Map && first['message'] is Map) {
      content = first['message']['content']?.toString() ?? '';
    }
    content = content.replaceAll(RegExp(r'^```[a-zA-Z]*\n?'), '').replaceAll(RegExp(r'\n?```$'), '').trim();
    final start = content.indexOf('{');
    final end = content.lastIndexOf('}');
    if (start < 0 || end <= start) throw ApiException('AI 分组返回格式不正确', code: 'AI_ERROR');
    Map<String, dynamic> data;
    try {
      data = jsonDecode(content.substring(start, end + 1)) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException('AI 分组返回不是合法 JSON', code: 'AI_ERROR');
    }
    final rawSets = data['sets'];
    if (rawSets is! List || rawSets.isEmpty) throw ApiException('AI 未返回套装分组', code: 'AI_ERROR');
    final result = <List<int>>[];
    final seen = <int>{};
    for (final rawSet in rawSets) {
      if (rawSet is! List) throw ApiException('AI 分组格式不正确', code: 'AI_ERROR');
      final group = <int>[];
      for (final raw in rawSet) {
        final idx = raw is int ? raw : int.tryParse('$raw');
        if (idx == null || idx < 0 || idx >= photos.length || seen.contains(idx)) {
          throw ApiException('AI 分组索引不合法', code: 'AI_ERROR');
        }
        seen.add(idx);
        group.add(idx);
      }
      if (group.isNotEmpty) {
        group.sort();
        result.add(group);
      }
    }
    if (seen.length != photos.length) {
      throw ApiException('AI 分组没有覆盖全部照片', code: 'AI_ERROR');
    }
    result.sort((a, b) => a.first.compareTo(b.first));
    return result;
  }
}
