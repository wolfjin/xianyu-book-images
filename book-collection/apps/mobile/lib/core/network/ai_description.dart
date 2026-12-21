import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../domain/description_policy.dart';
import '../domain/models.dart';
import 'api_exception.dart';

abstract class DescriptionOptimizer {
  Future<String> optimize({
    required BookSetCandidate set,
    required String ocrText,
  });
}

/// 客户端直接调用 OpenAI 兼容的 /chat/completions 接口，按固定闲鱼模板生成套装描述。
class OpenAiCompatibleDescriptionOptimizer implements DescriptionOptimizer {
  OpenAiCompatibleDescriptionOptimizer({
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
  Future<String> optimize({
    required BookSetCandidate set,
    required String ocrText,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty || apiKey.trim().isEmpty || model.trim().isEmpty) {
      throw ApiException('请先在「设置 → 大模型」填写接口地址、模型和 API Key', code: 'NOT_CONFIGURED');
    }
    final uri = Uri.parse('$base/chat/completions');
    final cleanTitle = DescriptionPolicy.cleanTitle(set.title);
    final seriesTitle = cleanTitle.endsWith('系列') ? cleanTitle : '$cleanTitle系列';
    final systemPrompt = '''
你是闲鱼二手书个人卖家，只输出商品描述正文，不要解释、不要 Markdown、不要标题、不要自由发挥。
必须严格套用以下固定格式，只能替换 [系列名]、[册数]、[出版社]、[作者介绍]、[适龄]：
[系列名]系列共[册数]本，[出版社]正版，[作者介绍]，适合[适龄]岁小朋友阅读。
$descriptionBodyTemplate

$shippingFooter
严格要求：
1) 不要使用“全套”字样；册数使用“系列共[册数]本”；
2) 不要自行增加“本套包含”或书名列举等额外段落；
3) 除上述可替换部分外，固定句子和物流段必须原样保留，不能增删或改写任何词；
4) [册数]必须等于给定的实际册数；
5) [出版社]填写给定出版社；出版社未知时，把“[出版社]正版”整段替换为“中文正版”；
6) [作者介绍]简短，如“毕翠克丝·波特经典童话”“王翠经典作品”；作者未知时写“经典儿童读物”；
7) [适龄]优先使用给定 OCR/资料里的年龄，没有则写 3-9；
8) 不要出现【书名】【出版社】【作者】【ISBN编码】等带方括号字段名；
9) 不要编造具体故事情节、价格、赠品或册数之外的信息。''';
    final userPrompt = '''
套装标题：$cleanTitle（输出时系列名写作“$seriesTitle”）
实际册数：${set.actualCount} 本
作者：${set.author.isEmpty ? '未知' : set.author}
出版社：${set.publisher.isEmpty ? '未知' : set.publisher}
封面/内页 OCR 参考：${ocrText.length > 500 ? ocrText.substring(0, 500) : ocrText}
''';
    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${apiKey.trim()}',
            },
            body: jsonEncode({
              'model': model.trim(),
              'temperature': 0.1,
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
    var content = '';
    final first = choices.first;
    if (first is Map && first['message'] is Map) {
      content = first['message']['content']?.toString() ?? '';
    }
    content = content.replaceAll(RegExp(r'^```[a-zA-Z]*\n?'), '').replaceAll(RegExp(r'\n?```$'), '').trim();
    if (content.isEmpty) {
      throw ApiException('AI 返回内容为空', code: 'AI_ERROR');
    }
    final errors = DescriptionPolicy.validate(description: content, actualCount: set.actualCount);
    if (errors.isNotEmpty) {
      throw ApiException('AI 生成描述不符合规则：${errors.first}', code: 'DESCRIPTION_INVALID');
    }
    return content;
  }
}
