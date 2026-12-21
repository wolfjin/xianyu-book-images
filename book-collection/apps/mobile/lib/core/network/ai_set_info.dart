import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../domain/description_policy.dart';
import '../domain/isbn.dart';
import '../domain/models.dart';
import '../imaging/vision_prep.dart';
import 'api_exception.dart';

class SetInfoResult {
  const SetInfoResult({
    this.title,
    this.author,
    this.publisher,
    this.isbn,
    this.ageRange,
    this.bookCount,
    this.description = '',
  });

  final String? title;
  final String? author;
  final String? publisher;
  final String? isbn;
  final String? ageRange;
  final int? bookCount;
  final String description;
}

/// 结合套装实拍图、OCR 文本与 ISBN，校正套装标题/作者/出版社/适龄并生成商品描述。
abstract class SetInfoEnricher {
  Future<SetInfoResult> enrich({
    required BookSetCandidate set,
    required String ocrText,
    required List<VisionImageInput> photos,
  });
}

class OpenAiCompatibleSetInfoEnricher implements SetInfoEnricher {
  OpenAiCompatibleSetInfoEnricher({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String apiKey;
  final String model;
  final http.Client _client;

  bool get _disableThinking {
    final text = '${baseUrl.toLowerCase()} ${model.toLowerCase()}';
    return text.contains('deepseek');
  }

  static const String _systemPrompt = '''你是闲鱼二手书商品的图书信息整理助手。请结合提供的实拍图、OCR 文本、已知 ISBN 和当前信息，准确识别这套书的系列名、作者、出版社、适龄范围和商品描述。
要求：
1. 以图片中书封/书脊/版权页上能看到的文字为准；图片文字不清时，可结合已知 ISBN 和 OCR 辅助判断；仍无法确定时沿用当前信息，不要编造。
2. title/series：准确的中文系列名或套装总名（例如“小兔彼得和他的朋友们”“可爱的数学”“14只老鼠”），不要带“全套/共N本/册数/出版社/作者/价格/正版”等字样，不要用“套装1”。
3. author/publisher：尽量准确；不确定可以沿用当前值或留空。
4. ageMin/ageMax：根据这套书的类型、出版社/封面标注和常见儿童阅读适龄给出整数年龄，范围 0~18，年龄小的在前；例如 3-6、3-9、6-12。
5. isbn：优先使用给定 ISBN（若有效）；若没有有效 ISBN 且图片/版权页能看清，可输出 13 位 ISBN；否则留空。不要编造。
6. description：严格按以下固定格式输出（只替换方括号内容），必须以“[系列名]系列共[实际册数]本…”直接开头，不要在描述最前面单独写一行标题或书名：
[系列名]系列共[实际册数]本，[出版社]正版，[作者介绍]，适合[ageMin]-[ageMax]岁小朋友阅读。
$descriptionBodyTemplate

$shippingFooter
其中：
- [系列名]使用 series（如果它已经以“系列”结尾，不要重复加“系列”）；
- [实际册数]必须等于给定的实际册数；
- [出版社]使用 publisher，未知时用“中文正版”；
- [作者介绍]简短准确，如“毕翠克丝·波特经典童话”“岩村和朗经典绘本”“王翠经典作品”，未知用“经典儿童读物”；
- 不要出现“全套”“本套包含”或【书名】等字段名；
- 不要编造具体故事情节、价格、赠品等未在图片/已知信息中出现的内容。
7. 只输出严格 JSON，不要 Markdown，不要解释：
{"title":"系列名","series":"系列名","author":"作者","publisher":"出版社","isbn":"13位ISBN或空","ageMin":3,"ageMax":9,"description":"完整商品描述正文"}''';

  static const String _countPrompt = '''这些是同一套书的多张实拍图（联系表，编号只是图片顺序，不代表书的数量）。请判断“这套书一共有几本不同的书”：
- 以画面中能看到的“不同书本”为准：重点看第一张通常存在的整体照（几本书摆在一起），数清里面有多少本不同的书；
- 后续封面/内页可能是同一本书的不同角度，不要重复计数；
- 不要根据照片张数、不要根据“这个系列通常有多少册”猜测；看不到足够信息时给出最合理估计。
只输出严格 JSON，不要解释：{"bookCount": 数字, "confidence": 0到1的小数, "reason":"简短依据"}''';

  @override
  Future<SetInfoResult> enrich({
    required BookSetCandidate set,
    required String ocrText,
    required List<VisionImageInput> photos,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final key = apiKey.trim();
    final modelName = model.trim();
    if (base.isEmpty || key.isEmpty || modelName.isEmpty) {
      throw ApiException('请先在「设置 → 大模型」填写 API 地址、模型和 API Key', code: 'NOT_CONFIGURED');
    }
    final n = photos.length;
    final cols = n <= 2 ? 1 : (n <= 4 ? 2 : (n <= 9 ? 3 : 4));
    final tile = n <= 2 ? 560 : (n <= 4 ? 480 : (n <= 9 ? 420 : 360));
    final sheet = await buildVisionContactSheet(photos, cols: cols, tile: tile, labelHeight: 40);
    final sheetUrl = 'data:image/jpeg;base64,${base64Encode(sheet)}';

    int? bookCount;
    try {
      final countContent = await _chat(
        [
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': _countPrompt},
              {'type': 'image_url', 'image_url': {'url': sheetUrl}},
            ],
          }
        ],
        maxTokens: 300,
      );
      final countData = _extractJson(countContent);
      final parsed = _toInt(countData['bookCount']);
      if (parsed != null && parsed >= 1 && parsed <= 200) {
        bookCount = parsed;
      }
    } catch (_) {
      bookCount = null;
    }

    final effectiveCount = bookCount ?? set.actualCount;
    final ocrTrimmed = ocrText.length > 800 ? ocrText.substring(0, 800) : ocrText;
    final userText = '''
下面是同一套书的实拍图联系表（左上角标了 #1..#N，可能是整体照、封面、内页等），请结合图片和已知信息整理。

已知信息（可能不准确，请结合图片校正）：
- 当前标题：${set.title.trim().isEmpty ? '未知' : set.title.trim()}
- 当前 ISBN：${isValidIsbn13(set.isbn) ? set.isbn : '无'}${set.isbnSource == null ? '' : '（来源：${set.isbnSource}）'}
- 当前作者：${set.author.trim().isEmpty ? '未知' : set.author.trim()}
- 当前出版社：${set.publisher.trim().isEmpty ? '未知' : set.publisher.trim()}
- 实际册数：$effectiveCount 本（已按图片中可见书本数校对，描述里的册数必须用这个数字）

OCR 文本：
${ocrTrimmed.isEmpty ? '（无）' : ocrTrimmed}
''';
    String content;
    try {
      content = await _chat(
        [
          {'role': 'system', 'content': _systemPrompt},
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': userText},
              {'type': 'image_url', 'image_url': {'url': sheetUrl}},
            ],
          },
        ],
        maxTokens: 1000,
      );
    } catch (_) {
      if (bookCount != null) {
        return SetInfoResult(bookCount: bookCount);
      }
      rethrow;
    }
    final data = _extractJson(content);
    final title = _cleanTitle(data['title'] ?? data['series']);
    final author = _cleanMeta(data['author']);
    final publisher = _cleanMeta(data['publisher']);
    String? isbn;
    final rawIsbn = data['isbn']?.toString() ?? '';
    if (rawIsbn.trim().isNotEmpty) {
      final extracted = extractIsbn(rawIsbn);
      final normalized = normalizeIsbn(rawIsbn);
      if (extracted != null) {
        isbn = extracted;
      } else if (isValidIsbn13(normalized)) {
        isbn = normalized;
      }
    }
    final ageRange = _parseAgeRange(data);
    var description = data['description']?.toString() ?? '';
    description = description
        .replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '')
        .replaceAll(RegExp(r'\s*```$'), '')
        .replaceAll('\r\n', '\n')
        .trim();
    return SetInfoResult(
      title: title,
      author: author,
      publisher: publisher,
      isbn: isbn,
      ageRange: ageRange,
      bookCount: bookCount,
      description: description,
    );
  }

  Future<String> _chat(List<Map<String, dynamic>> messages, {required int maxTokens}) async {
    final uri = Uri.parse('${baseUrl.trim().replaceAll(RegExp(r'/+$'), '')}/chat/completions');
    final body = jsonEncode({
      'model': model.trim(),
      'temperature': 0,
      'max_tokens': maxTokens,
      if (_disableThinking) 'reasoning_effort': 'none',
      'messages': messages,
    });
    http.Response? res;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        res = await _client
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${apiKey.trim()}',
              },
              body: body,
            )
            .timeout(const Duration(seconds: 45));
        if (res.statusCode == 429 || res.statusCode >= 500) {
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 800));
            continue;
          }
        }
        break;
      } on TimeoutException {
        throw ApiException('AI 接口请求超时，请检查网络或接口地址', code: 'TIMEOUT', statusCode: 408);
      } catch (e) {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        throw ApiException('AI 接口连接失败：$e', code: 'NETWORK_ERROR');
      }
    }
    if (res == null) {
      throw ApiException('AI 接口请求失败', code: 'AI_ERROR');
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
    final first = choices.first;
    var content = '';
    if (first is Map && first['message'] is Map) {
      content = first['message']['content']?.toString() ?? '';
    }
    if (content.trim().isEmpty) {
      throw ApiException('AI 返回内容为空，请确认模型支持图片输入', code: 'AI_ERROR');
    }
    return content;
  }

  static Map<String, dynamic> _extractJson(String content) {
    var text = content.trim();
    text = text.replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceAll(RegExp(r'\s*```$'), '');
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(text.substring(start, end + 1));
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }
    throw ApiException('AI 返回格式不正确', code: 'AI_ERROR');
  }

  static String? _cleanTitle(dynamic raw) {
    if (raw == null) return null;
    var text = raw.toString().trim();
    if (text.isEmpty) return null;
    text = DescriptionPolicy.cleanTitle(text);
    text = text.replaceAll(RegExp(r'[（(]\s*(全|共)?\s*\d+\s*[册本]\s*[）)]'), '').trim();
    if (text.isEmpty || text.length > 40) return null;
    if (text.startsWith('套装') || text.startsWith('待确认')) return null;
    if (RegExp(r'^(未知|无|不确定|不详)$').hasMatch(text)) return null;
    return text;
  }

  static String? _cleanMeta(dynamic raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    if (text.isEmpty || text.length > 50) return null;
    if (RegExp(r'^(未知|无|不确定|不详|未知作者|未知出版社)$').hasMatch(text)) return null;
    return text;
  }

  static String? _parseAgeRange(Map<String, dynamic> data) {
    int? minAge = _toInt(data['ageMin']);
    int? maxAge = _toInt(data['ageMax']);
    if ((minAge == null || maxAge == null) && (data['ageRange'] != null || data['ageText'] != null)) {
      final raw = (data['ageRange'] ?? data['ageText']).toString();
      final match = RegExp(r'(\d{1,2})\s*[-~至到]\s*(\d{1,2})').firstMatch(raw);
      if (match != null) {
        minAge ??= int.tryParse(match.group(1)!);
        maxAge ??= int.tryParse(match.group(2)!);
      } else {
        final single = int.tryParse(RegExp(r'\d{1,2}').firstMatch(raw)?.group(0) ?? '');
        if (single != null) {
          minAge ??= single;
          maxAge ??= single;
        }
      }
    }
    if (minAge == null || maxAge == null) return null;
    if (minAge < 0 || maxAge > 18 || minAge > maxAge) return null;
    return '$minAge-$maxAge';
  }

  static int? _toInt(dynamic raw) {
    if (raw is num) return raw.round();
    return int.tryParse('${raw ?? ''}'.trim());
  }
}
