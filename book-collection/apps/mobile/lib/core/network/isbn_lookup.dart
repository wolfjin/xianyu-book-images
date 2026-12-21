import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../domain/grouping_policy.dart';
import '../domain/isbn.dart';
import '../domain/models.dart';
import 'api_exception.dart';

abstract class IsbnLookup {
  Future<List<IsbnCandidate>> lookup({
    String? ocrText,
    String? title,
    String? author,
    String? publisher,
  });
}

/// 客户端直接访问公开图书数据源查找 ISBN：
/// 1) 豆瓣读书（搜索建议 + 书目页，适合中文童书）；
/// 2) 360 搜索（从网页快照提取 ISBN 与出版社/作者）；
/// 3) 兜底 Google Books / Open Library。
class PublicIsbnLookup implements IsbnLookup {
  PublicIsbnLookup({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  final Map<String, List<IsbnCandidate>> _cache = {};

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36';

  @override
  Future<List<IsbnCandidate>> lookup({
    String? ocrText,
    String? title,
    String? author,
    String? publisher,
  }) async {
    final cleanTitle = _meaningfulTitle(title);
    final titleCandidates = <String>[];
    if (cleanTitle != null) titleCandidates.add(cleanTitle);
    final fromOcr = PhotoGroupingPolicy.titleCandidates(_ocrLines(ocrText ?? ''), max: 5);
    for (final c in fromOcr) {
      final cleaned = _meaningfulTitle(c);
      if (cleaned != null && !titleCandidates.contains(cleaned)) titleCandidates.add(cleaned);
    }
    final fallbackQuery = [title, author, publisher, ocrText]
        .where((s) => s != null && s.trim().isNotEmpty)
        .join(' ')
        .trim();
    if (titleCandidates.isEmpty && fallbackQuery.isEmpty) return const [];
    final cacheKey = '${titleCandidates.join('|')}#${fallbackQuery.hashCode}';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    // 1) 豆瓣读书：先搜书目，再读取书目页里的 ISBN/作者/出版社
    for (final q in titleCandidates.take(2)) {
      try {
        final result = await _doubanLookup(q);
        if (result.isNotEmpty) {
          _cache[cacheKey] = result;
          return result;
        }
      } catch (_) {}
    }

    // 2) 360 搜索：从搜索结果摘要中识别 ISBN
    final webQueries = <String>[];
    for (final q in titleCandidates) {
      final query = '$q ISBN';
      if (!webQueries.contains(query)) webQueries.add(query);
    }
    if (cleanTitle != null && author != null && author.trim().isNotEmpty) {
      final q = '$cleanTitle ${author.trim()} ISBN';
      if (!webQueries.contains(q)) webQueries.insert(0, q);
    }
    for (final q in webQueries.take(3)) {
      try {
        final result = await _soSearch(q, titleHint: cleanTitle ?? q.replaceAll('ISBN', '').trim());
        if (result.isNotEmpty) {
          _cache[cacheKey] = result;
          return result;
        }
      } catch (_) {}
    }

    // 3) 兜底：Google Books -> Open Library
    if (fallbackQuery.isNotEmpty) {
      try {
        final candidates = await _googleBooks(fallbackQuery);
        if (candidates.isNotEmpty) {
          _cache[cacheKey] = candidates;
          return candidates;
        }
      } catch (_) {}
      try {
        final candidates = await _openLibrary(fallbackQuery);
        if (candidates.isNotEmpty) {
          _cache[cacheKey] = candidates;
          return candidates;
        }
      } catch (_) {}
    }
    _cache[cacheKey] = const [];
    return const [];
  }

  List<String> _ocrLines(String ocrText) {
    return ocrText
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }

  String? _meaningfulTitle(String? raw) {
    if (raw == null) return null;
    final t = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length < 2) return null;
    if (t.startsWith('套装') || t.startsWith('待确认')) return null;
    if (RegExp(r'^[0-9\-]+$').hasMatch(t)) return null;
    return t;
  }

  Future<http.Response> _get(Uri uri, {Duration timeout = const Duration(seconds: 6)}) {
    return _client.get(
      uri,
      headers: {
        'User-Agent': _ua,
        'Accept': 'text/html,application/json,application/xhtml+xml,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
      },
    ).timeout(timeout);
  }

  Future<List<IsbnCandidate>> _doubanLookup(String query) async {
    final suggestUri = Uri.https('book.douban.com', '/j/subject_suggest', {'q': query});
    final res = await _get(suggestUri, timeout: const Duration(seconds: 5));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final decoded = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (decoded is! List) return const [];
    final suggestions = <Map<String, dynamic>>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      if (item['type'] != null && item['type'] != 'b') continue;
      final map = Map<String, dynamic>.from(item);
      final t = map['title']?.toString() ?? '';
      if (t.isEmpty) continue;
      if (!_titleMatches(query, t)) continue;
      suggestions.add(map);
    }
    if (suggestions.isEmpty) return const [];
    suggestions.sort((a, b) => _titleScore(query, b['title']?.toString() ?? '')
        .compareTo(_titleScore(query, a['title']?.toString() ?? '')));
    final out = <IsbnCandidate>[];
    for (final s in suggestions.take(2)) {
      final id = s['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final title = s['title']?.toString() ?? query;
      final author = s['author_name']?.toString() ?? '';
      try {
        final pageUri = Uri.parse('https://book.douban.com/subject/$id/');
        final pageRes = await _get(pageUri, timeout: const Duration(seconds: 6));
        if (pageRes.statusCode < 200 || pageRes.statusCode >= 300) continue;
        final html = utf8.decode(pageRes.bodyBytes, allowMalformed: true);
        final plain = _htmlToText(html);
        final isbnMatch = RegExp(r'ISBN[^0-9]{0,20}(97[89][0-9\- ]{10,16})').firstMatch(plain);
        final rawIsbn = isbnMatch?.group(1) ?? '';
        final isbn = extractIsbn(rawIsbn) ??
            (isValidIsbn13(normalizeIsbn(rawIsbn)) ? normalizeIsbn(rawIsbn) : null);
        if (isbn == null) continue;
        var pub = _fieldAfter(plain, '出版社');
        if (pub.isEmpty) {
          final m = RegExp(r'出版社[：:]\s*([^ ]{2,30})').firstMatch(plain);
          pub = m?.group(1) ?? '';
        }
        var auth = author;
        if (auth.isEmpty) auth = _fieldAfter(plain, '作者');
        out.add(IsbnCandidate(
          isbn: isbn,
          title: title,
          author: auth,
          publisher: pub,
          confidence: 0.86,
        ));
      } catch (_) {
        continue;
      }
    }
    return out;
  }

  String _fieldAfter(String plain, String label) {
    final m = RegExp('$label[：:]\\s*([^ ]{2,40})').firstMatch(plain);
    if (m == null) return '';
    return m.group(1)!.replaceAll(RegExp(r'[／/|].*$'), '').trim();
  }

  bool _titleMatches(String query, String candidate) {
    return _titleScore(query, candidate) >= 0.55;
  }

  double _titleScore(String query, String candidate) {
    final q = _normTitle(query);
    final c = _normTitle(candidate);
    if (q.isEmpty || c.isEmpty) return 0;
    if (q == c) return 1.0;
    if (c.contains(q) || q.contains(c)) return 0.95;
    final qs = q.split('').toSet();
    final cs = c.split('').toSet();
    final common = qs.intersection(cs).length;
    final minLen = qs.length < cs.length ? qs.length : cs.length;
    return minLen == 0 ? 0 : common / minLen;
  }

  String _normTitle(String s) {
    return s
        .replaceAll(RegExp(r'[《》【】\[\]（）()「」『』“”·:：,，。.\-—_\s]'), '')
        .replaceAll(RegExp(r'(全|共)?[0-9一二三四五六七八九十两]+[册本]'), '')
        .toLowerCase();
  }

  String _htmlToText(String html) {
    var s = html
        .replaceAll(RegExp(r'<script[\s\S]*?</script>|<style[\s\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    s = s
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1)!, radix: 16);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    }).replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1)!);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  Future<List<IsbnCandidate>> _soSearch(String query, {required String titleHint}) async {
    final uri = Uri.https('www.so.com', '/s', {'q': query});
    final res = await _get(uri, timeout: const Duration(seconds: 6));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final plain = _htmlToText(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (plain.isEmpty) return const [];
    final matches = RegExp(r'97[89](?:[\s-]?\d){10}').allMatches(plain).toList();
    if (matches.isEmpty) return const [];
    final hintNorm = _normTitle(titleHint);
    final hintTokens = <String>[];
    for (var i = 0; i + 1 < hintNorm.length; i++) {
      hintTokens.add(hintNorm.substring(i, i + 2));
    }
    final scores = <String, double>{};
    final counts = <String, int>{};
    final snippets = <String, String>{};
    for (final m in matches) {
      final isbn = extractIsbn(m.group(0)!);
      if (isbn == null) continue;
      final start = m.start - 140 < 0 ? 0 : m.start - 140;
      final end = m.end + 140 > plain.length ? plain.length : m.end + 140;
      final win = plain.substring(start, end);
      final winNorm = _normTitle(win);
      var score = 1.0;
      if (win.contains('ISBN') || win.toLowerCase().contains('isbn')) score += 2.0;
      if (hintNorm.isNotEmpty) {
        if (winNorm.contains(hintNorm)) {
          score += 4.0;
        } else if (hintTokens.isNotEmpty) {
          var hit = 0;
          for (final tok in hintTokens.toSet()) {
            if (winNorm.contains(tok)) hit += 1;
          }
          score += (hit / hintTokens.toSet().length).clamp(0.0, 1.0) * 2.5;
        }
      }
      var occurrences = 1;
      for (final other in matches) {
        if (other.start != m.start && extractIsbn(other.group(0)!) == isbn) occurrences += 1;
      }
      score += occurrences * 1.2;
      scores[isbn] = (scores[isbn] ?? 0) + score;
      counts[isbn] = (counts[isbn] ?? 0) + 1;
      snippets.putIfAbsent(isbn, () => win);
    }
    if (scores.isEmpty) return const [];
    var best = scores.entries.first;
    for (final e in scores.entries) {
      if (e.value > best.value) best = e;
    }
    // 有明确书名时，要求结果摘要里确实出现书名或 ISBN 标记，避免抓到无关推荐 ISBN
    if (hintNorm.isNotEmpty && best.value < 3.0) return const [];
    final win = snippets[best.key] ?? '';
    final author = RegExp(r'作者[:：]\s*([^ ]{1,24})').firstMatch(win)?.group(1) ?? '';
    final publisher = RegExp(r'出版社[:：]\s*([^ ]{1,24})').firstMatch(win)?.group(1) ?? '';
    return [
      IsbnCandidate(
        isbn: best.key,
        title: _meaningfulTitle(titleHint) ?? '',
        author: author,
        publisher: publisher,
        confidence: 0.72,
      ),
    ];
  }

  Future<List<IsbnCandidate>> _googleBooks(String q) async {
    final uri = Uri.https('www.googleapis.com', '/books/v1/volumes', {'q': q, 'maxResults': '5'});
    final res = await _client.get(uri).timeout(const Duration(seconds: 3));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is! Map) return const [];
    final items = decoded['items'];
    if (items is! List) return const [];
    final out = <IsbnCandidate>[];
    for (final item in items) {
      if (item is! Map) continue;
      final info = item['volumeInfo'];
      if (info is! Map) continue;
      String? isbn;
      final ids = info['industryIdentifiers'];
      if (ids is List) {
        for (final id in ids) {
          if (id is Map && id['type'] == 'ISBN_13') {
            final candidate = normalizeIsbn(id['identifier']?.toString() ?? '');
            if (isValidIsbn13(candidate)) {
              isbn = candidate;
              break;
            }
          }
        }
      }
      if (isbn == null) continue;
      final authors = info['authors'];
      out.add(IsbnCandidate(
        isbn: isbn,
        title: info['title']?.toString() ?? '',
        author: authors is List ? authors.join('、') : '',
        publisher: info['publisher']?.toString() ?? '',
        confidence: 0.78,
      ));
    }
    return out;
  }

  Future<List<IsbnCandidate>> _openLibrary(String q) async {
    final uri = Uri.https('openlibrary.org', '/search.json', {'q': q, 'limit': '5'});
    final res = await _client.get(uri).timeout(const Duration(seconds: 3));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is! Map) return const [];
    final docs = decoded['docs'];
    if (docs is! List) return const [];
    final out = <IsbnCandidate>[];
    for (final doc in docs) {
      if (doc is! Map) continue;
      final isbns = doc['isbn'];
      if (isbns is! List) continue;
      String? isbn;
      for (final raw in isbns) {
        final candidate = normalizeIsbn(raw?.toString() ?? '');
        if (isValidIsbn13(candidate)) {
          isbn = candidate;
          break;
        }
      }
      if (isbn == null) continue;
      final authors = doc['author_name'];
      final publishers = doc['publisher'];
      out.add(IsbnCandidate(
        isbn: isbn,
        title: doc['title']?.toString() ?? '',
        author: authors is List ? authors.take(2).join('、') : '',
        publisher: publishers is List ? publishers.first.toString() : '',
        confidence: 0.62,
      ));
    }
    return out;
  }
}

/// 客户端直接调用 OpenAI 兼容大模型，从 OCR 文本/书名推断套装 ISBN。
/// 仅在本地识别失败且配置了大模型时使用；任何失败都返回空，由上层继续兜底。
class OpenAiCompatibleIsbnLookup implements IsbnLookup {
  OpenAiCompatibleIsbnLookup({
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
  Future<List<IsbnCandidate>> lookup({
    String? ocrText,
    String? title,
    String? author,
    String? publisher,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final key = apiKey.trim();
    final modelName = model.trim();
    if (base.isEmpty || key.isEmpty || modelName.isEmpty) return const [];
    final material = [
      if (title != null && title.trim().isNotEmpty) '套装标题：${title.trim()}',
      if (ocrText != null && ocrText.trim().isNotEmpty) 'OCR 文本（可能有多个分册书名）：${ocrText.trim()}',
      if (author != null && author.trim().isNotEmpty) '作者：${author.trim()}',
      if (publisher != null && publisher.trim().isNotEmpty) '出版社：${publisher.trim()}',
    ].join('\n');
    if (material.isEmpty) return const [];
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
                  'content': '你是图书 ISBN 查询助手。根据用户提供的套装书名和封面/内页 OCR 文字，找出这套书（或其中任一代表分册）的 13 位 ISBN。'
                      '只输出一个 JSON 对象，不要 Markdown、不要解释：'
                      '{"title":"书名","author":"作者","publisher":"出版社","isbn":"13位ISBN"}。'
                      'ISBN 必须以 978 或 979 开头且校验位正确；无法确定时输出 {}。不要编造不存在的 ISBN。',
                },
                {'role': 'user', 'content': material.length > 1000 ? material.substring(0, 1000) : material},
              ],
            }),
          )
          .timeout(const Duration(seconds: 18));
    } on TimeoutException {
      throw ApiException('大模型 ISBN 查询超时', code: 'TIMEOUT', statusCode: 408);
    } catch (e) {
      throw ApiException('大模型 ISBN 查询连接失败：$e', code: 'NETWORK_ERROR');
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
        '大模型 ISBN 查询失败：${message ?? 'HTTP ${res.statusCode}'}',
        code: 'AI_ERROR',
        statusCode: res.statusCode,
      );
    }
    final choices = parsed['choices'];
    if (choices is! List || choices.isEmpty) return const [];
    var content = '';
    final first = choices.first;
    if (first is Map && first['message'] is Map) {
      content = first['message']['content']?.toString() ?? '';
    }
    if (content.trim().isEmpty) return const [];
    content = content
        .replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '')
        .replaceAll(RegExp(r'\s*```$'), '')
        .trim();
    final start = content.indexOf('{');
    final end = content.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(content.substring(start, end + 1));
        if (decoded is Map) {
          final data = Map<String, dynamic>.from(decoded);
          final rawIsbn = data['isbn']?.toString() ?? '';
          final isbn = extractIsbn(rawIsbn) ??
              (isValidIsbn13(normalizeIsbn(rawIsbn)) ? normalizeIsbn(rawIsbn) : null);
          if (isbn != null) {
            return [
              IsbnCandidate(
                isbn: isbn,
                title: data['title']?.toString() ?? title ?? '',
                author: data['author']?.toString() ?? '',
                publisher: data['publisher']?.toString() ?? '',
                confidence: 0.7,
              ),
            ];
          }
        }
      } catch (_) {}
    }
    // 模型偶尔返回纯文本说明，兜底从文本里提取 13 位 ISBN
    final fromText = extractIsbn(content);
    if (fromText != null) {
      return [
        IsbnCandidate(
          isbn: fromText,
          title: title ?? '',
          author: author ?? '',
          publisher: publisher ?? '',
          confidence: 0.6,
        ),
      ];
    }
    return const [];
  }
}
