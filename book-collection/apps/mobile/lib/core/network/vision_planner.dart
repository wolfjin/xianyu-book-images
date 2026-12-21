import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../imaging/image_processor.dart';
import '../imaging/vision_prep.dart';
import 'api_exception.dart';

class VisionPhotoPlan {
  const VisionPhotoPlan({
    required this.rotationDeg,
    required this.crop,
    this.confidence = 0.8,
  });

  final int rotationDeg;
  final NormalizedCrop crop;
  final double confidence;
}

/// 视觉大模型规划：旋转、裁剪框、方向校验与套装分组。
/// 分组索引使用 0 起始下标。
abstract class VisionPlanner {
  Future<VisionPhotoPlan> planPhoto(Uint8List originalBytes);

  /// 返回还需顺时针旋转的角度（0/90/180/270），0 表示已正立。
  Future<int> verifyUpright(Uint8List processedBytes);

  Future<List<List<int>>> groupPhotos(List<VisionImageInput> photos);
}

class OpenAiCompatibleVisionPlanner implements VisionPlanner {
  OpenAiCompatibleVisionPlanner({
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

  static const String _planPrompt = '''这是一张叠了坐标网格的图书照片（图上红色网格标了 0-1000 的归一化坐标，x 从左到右，y 从上到下）。
请判断：
1. 需要顺时针旋转多少度（只能是 0/90/180/270）才能让书/页面上的文字和封面图案正立可读；
2. 找出画面中“所有书本/书页”的整体裁剪框，排除桌面、地板、墙面等背景；如果有多本书，框住所有书；框要尽量贴合主体，四周可留约 1% 安全边距。用归一化坐标 [x1,y1,x2,y2]（0-1000），这个坐标基于你现在看到的这张旋转前的图。
只输出严格 JSON，不要 Markdown，不要解释：
{"rotation":0,"crop":[x1,y1,x2,y2],"confidence":0.9}''';

  static const String _verifyPrompt = '''这是经过旋转和裁剪后的图书图片。请判断书/页面上的文字和封面图案是否正立：
- 已经正立：correction = 0
- 上下颠倒：correction = 180
- 侧躺，需要顺时针旋转 90° 才正立：correction = 90
- 侧躺，需要顺时针旋转 270°（逆时针 90°）才正立：correction = 270
只输出严格 JSON，不要解释：{"correction":0}''';

  static const String _groupPrompt = '''这是一张图书商品照片的联系表，每个格子左上角标了编号 #1 到 #N，编号顺序就是拍摄顺序。
这些照片要按“套装”分组放到闲鱼上卖：同一套书（同一系列/同一批书）的合影、封面、内页、ISBN/封底照片属于同一组。
通常每套的第一张是几本书放在一起的合影（整体照），后面是这个套装的封面/内页/ISBN 图；下一套又从整体照开始。
请仔细观察每张图里的书封面、标题、插画，把所有照片分成若干套。要求：
1. 每个编号必须且只能出现一次，不能遗漏；
2. 每组内的编号按从小到大排列；
3. 保持套装的先后顺序；
4. 只输出严格 JSON，不要 Markdown 和解释：{"sets":[[1,2,3],[4,5]]}''';

  @override
  Future<VisionPhotoPlan> planPhoto(Uint8List originalBytes) async {
    final jpeg = await prepareVisionJpeg(originalBytes, maxSide: 768, quality: 75, withGrid: true);
    final content = await _chat(
      [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': _planPrompt},
            {'type': 'image_url', 'image_url': {'url': _dataUrl(jpeg)}},
          ],
        }
      ],
      maxTokens: 250,
    );
    final data = _extractJson(content);
    final rotation = _parseRotation(data['rotation']);
    final crop = _parseCrop(data['crop']);
    final confidenceRaw = data['confidence'];
    final confidence = confidenceRaw is num ? confidenceRaw.toDouble() : double.tryParse('${confidenceRaw ?? ''}') ?? 0.8;
    return VisionPhotoPlan(rotationDeg: rotation, crop: crop, confidence: confidence);
  }

  @override
  Future<int> verifyUpright(Uint8List processedBytes) async {
    final jpeg = await prepareVisionJpeg(processedBytes, maxSide: 640, quality: 75, withGrid: false);
    final content = await _chat(
      [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': _verifyPrompt},
            {'type': 'image_url', 'image_url': {'url': _dataUrl(jpeg)}},
          ],
        }
      ],
      maxTokens: 100,
    );
    final data = _extractJson(content);
    return _parseRotation(data['correction']);
  }

  @override
  Future<List<List<int>>> groupPhotos(List<VisionImageInput> photos) async {
    if (photos.isEmpty) return const [];
    final sheet = await buildVisionContactSheet(photos);
    final content = await _chat(
      [
        {
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text': _groupPrompt.replaceAll('#1 到 #N', '#1 到 #${photos.length}'),
            },
            {'type': 'image_url', 'image_url': {'url': _dataUrl(sheet)}},
          ],
        }
      ],
      maxTokens: 800,
    );
    return _parseGroups(_extractJson(content), photos.length);
  }

  String _dataUrl(Uint8List jpeg) => 'data:image/jpeg;base64,${base64Encode(jpeg)}';

  Future<String> _chat(List<Map<String, dynamic>> messages, {required int maxTokens}) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final key = apiKey.trim();
    final modelName = model.trim();
    if (base.isEmpty || key.isEmpty || modelName.isEmpty) {
      throw ApiException('请先在「设置 → 大模型」填写 API 地址、模型和 API Key', code: 'NOT_CONFIGURED');
    }
    final uri = Uri.parse('$base/chat/completions');
    final body = jsonEncode({
      'model': modelName,
      'temperature': 0,
      'max_tokens': maxTokens,
      if (_disableThinking) 'reasoning_effort': 'none',
      'messages': messages,
    });
    http.Response? res;
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        res = await _client
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $key',
              },
              body: body,
            )
            .timeout(const Duration(seconds: 30));
        if (res.statusCode == 429 || res.statusCode >= 500) {
          lastError = ApiException('AI 接口繁忙（HTTP ${res.statusCode}）', code: 'AI_ERROR', statusCode: res.statusCode);
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 800));
            continue;
          }
        }
        break;
      } on TimeoutException {
        throw ApiException('AI 接口请求超时，请检查网络或接口地址', code: 'TIMEOUT', statusCode: 408);
      } catch (e) {
        lastError = ApiException('AI 接口连接失败：$e', code: 'NETWORK_ERROR');
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        rethrow;
      }
    }
    if (res == null) {
      throw lastError ?? ApiException('AI 接口请求失败', code: 'AI_ERROR');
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

  static int _parseRotation(dynamic raw) {
    int? value;
    if (raw is num) {
      value = raw.toInt();
    } else {
      value = int.tryParse('${raw ?? ''}'.trim());
    }
    if (value == null) {
      throw ApiException('AI 返回的旋转角度不合法', code: 'AI_ERROR');
    }
    final normalized = ((value % 360) + 360) % 360;
    if (normalized != 0 && normalized != 90 && normalized != 180 && normalized != 270) {
      throw ApiException('AI 返回的旋转角度不合法', code: 'AI_ERROR');
    }
    return normalized;
  }

  static NormalizedCrop _parseCrop(dynamic raw) {
    if (raw is! List || raw.length != 4) {
      throw ApiException('AI 返回的裁剪框不合法', code: 'AI_ERROR');
    }
    final values = <double>[];
    for (final v in raw) {
      double? d;
      if (v is num) {
        d = v.toDouble();
      } else {
        d = double.tryParse('${v ?? ''}'.trim());
      }
      if (d == null || d.isNaN || d.isInfinite) {
        throw ApiException('AI 返回的裁剪框不合法', code: 'AI_ERROR');
      }
      values.add(d);
    }
    final maxValue = values.reduce(math.max);
    final scale = maxValue <= 1.0 ? 1.0 : 1000.0;
    final x1 = (values[0] / scale).clamp(0.0, 1.0);
    final y1 = (values[1] / scale).clamp(0.0, 1.0);
    final x2 = (values[2] / scale).clamp(0.0, 1.0);
    final y2 = (values[3] / scale).clamp(0.0, 1.0);
    final lx = math.min(x1, x2);
    final rx = math.max(x1, x2);
    final ty = math.min(y1, y2);
    final by = math.max(y1, y2);
    if (rx - lx < 0.05 || by - ty < 0.05) {
      throw ApiException('AI 返回的裁剪框过小', code: 'AI_ERROR');
    }
    return NormalizedCrop(lx, ty, rx, by);
  }

  static List<List<int>> _parseGroups(Map<String, dynamic> data, int count) {
    final rawSets = data['sets'];
    if (rawSets is! List || rawSets.isEmpty) {
      throw ApiException('AI 未返回套装分组', code: 'AI_ERROR');
    }
    final result = <List<int>>[];
    final seen = <int>{};
    for (final rawSet in rawSets) {
      if (rawSet is! List) {
        throw ApiException('AI 分组格式不正确', code: 'AI_ERROR');
      }
      final group = <int>[];
      for (final raw in rawSet) {
        final oneBased = raw is int ? raw : int.tryParse('$raw');
        if (oneBased == null) {
          throw ApiException('AI 分组编号不合法', code: 'AI_ERROR');
        }
        final idx = oneBased - 1;
        if (idx < 0 || idx >= count || !seen.add(idx)) {
          throw ApiException('AI 分组索引不合法', code: 'AI_ERROR');
        }
        group.add(idx);
      }
      if (group.isEmpty) {
        throw ApiException('AI 分组包含空组', code: 'AI_ERROR');
      }
      group.sort();
      result.add(group);
    }
    if (seen.length != count) {
      throw ApiException('AI 分组没有覆盖全部照片', code: 'AI_ERROR');
    }
    result.sort((a, b) => a.first.compareTo(b.first));
    return result;
  }
}
