import 'isbn.dart';
import 'models.dart';

class PhotoGroup {
  PhotoGroup({required this.key, required this.titleHint, required this.photos});
  final String key;
  final String titleHint;
  final List<PhotoItem> photos;
}

class PhotoGroupingPolicy {
  static final RegExp _generic = RegExp(r'^(img|image|dsc|dscn|pxl|photo|picture|screenshot|wx_camera|image_picker|mmexport|micromsg|微信图片)', caseSensitive: false);
  static final RegExp _trailingToken = RegExp(
    r'^(isbn\d*|条码|barcode|\d+|封面|封底|内页|细节|back|front|cover)$',
    caseSensitive: false,
  );
  static final RegExp _isbnPage = RegExp(r'(isbn|条码|barcode|封底)', caseSensitive: false);

  static bool isIsbnPageName(String name) => _isbnPage.hasMatch(name);

  static String? filenamePrefix(String name) {
    var base = name;
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    base = base.replaceAll(RegExp(r'[（(]\d+[)）]'), '').trim();
    final parts = base.split(RegExp(r'[_\-\s]+')).where((p) => p.isNotEmpty).toList();
    if (parts.length <= 1) return null;
    while (parts.length > 1 && _trailingToken.hasMatch(parts.last)) {
      parts.removeLast();
    }
    final prefix = parts.join(' ').trim();
    if (prefix.isEmpty || _generic.hasMatch(prefix)) return null;
    return prefix;
  }

  static bool isIsbnMarker(PhotoItem p) {
    return p.isIsbnPage ||
        isIsbnPageName(p.name) ||
        (p.isbn != null && isValidIsbn13(p.isbn!));
  }

  /// 分组规则：
  /// 1) 若文件名存在多个有意义的前缀（如“五步学画_1”），按前缀分组（兼容旧批次）；
  /// 2) 否则按用户拍摄顺序分组：多本书合影是一套的第一张，遇到它结束上一套；
  ///    ISBN 图（本套最后一张）结束当前套装；
  /// 3) 没有 ISBN 的批次同样按多书合影切分；不足 3 张的异常碎片并回前一套。
  static List<PhotoGroup> group(List<PhotoItem> photos) {
    if (photos.isEmpty) return const [];
    final distinctPrefixes = photos
        .map((p) => filenamePrefix(p.name))
        .whereType<String>()
        .toSet();
    if (distinctPrefixes.length > 1) {
      return _groupByPrefix(photos);
    }
    // 用户手动标记了“套装起始图”时，以手动标记为准，不再自动猜合影
    final manualStarts = photos.any((p) => p.isSetStart);
    if (!manualStarts) {
      // 自动分组：用带约束的动态规划把照片切成每套 3~9 张，ISBN 图必须作为一套结尾，
      // 整体照识别作为加分项、靠近 6 张的套型轻微加分；不满足约束的误检边界会被自动排除。
      final dpGroups = _segmentByDp(photos);
      if (dpGroups != null) {
        return [
          for (var i = 0; i < dpGroups.length; i++)
            PhotoGroup(
              key: 'seq:${i + 1}',
              titleHint: _titleHintForPhotos(dpGroups[i], i),
              photos: dpGroups[i],
            ),
        ];
      }
    }
    final raw = <List<PhotoItem>>[];
    var current = <PhotoItem>[];
    void closeCurrent() {
      if (current.isEmpty) return;
      raw.add(List<PhotoItem>.from(current));
      current = [];
    }
    for (final photo in photos) {
      // 起始图（手动标记，或自动识别的“多本书合影”）是一套书的第一张：在它之前结束上一套
      final startsSet = manualStarts ? photo.isSetStart : photo.multiBookHint;
      if (startsSet && current.isNotEmpty) {
        closeCurrent();
      }
      current.add(photo);
      // ISBN 图（非合影）结束当前套装
      if (!photo.multiBookHint && isIsbnMarker(photo)) {
        closeCurrent();
      }
    }
    closeCurrent();
    final merged = manualStarts ? raw : _mergeTinyGroups(raw);
    final fixed = manualStarts ? merged : _mergeSplitWithinSet(merged);
    final finalGroups = manualStarts ? fixed : _splitLongGroups(fixed);
    return [
      for (var i = 0; i < finalGroups.length; i++)
        PhotoGroup(
          key: 'seq:${i + 1}',
          titleHint: _titleHintForPhotos(finalGroups[i], i),
          photos: finalGroups[i],
        ),
    ];
  }

  static String _titleHintForPhotos(List<PhotoItem> photos, int index) {
    for (final p in photos) {
      final prefix = filenamePrefix(p.name);
      if (prefix != null && prefix.trim().isNotEmpty) return prefix.trim();
    }
    return '套装 ${index + 1}';
  }

  /// 把整批照片切成若干套，每套 3~9 张（实测通常 4~8 张）；
  /// 约束：ISBN 图只能作为某套的最后一张；整体照（multiBookHint）作为套首加分；
  /// 找不到合法切分时返回 null，回退到旧逻辑。
  static List<List<PhotoItem>>? _segmentByDp(List<PhotoItem> photos) {
    final n = photos.length;
    if (n == 0) return const [];
    const neg = -1000000.0;
    final best = List<double>.filled(n + 1, neg);
    final prev = List<int>.filled(n + 1, -1);
    best[0] = 0;
    for (var e = 1; e <= n; e++) {
      final end = e - 1;
      final endIsIsbn = isIsbnMarker(photos[end]);
      for (var len = 3; len <= 8; len++) {
        final s = e - len;
        if (s < 0) continue;
        if (best[s] <= neg / 2) continue;
        // ISBN 图必须是本套最后一张
        var valid = true;
        for (var k = s; k < end; k++) {
          if (isIsbnMarker(photos[k])) {
            valid = false;
            break;
          }
        }
        if (!valid) continue;
        // 每多切一套就付出固定代价，避免把一套书因为误检的“合影”多切一刀
        var score = -3.0;
        if (endIsIsbn) score += 3.0;
        if (photos[s].multiBookHint) {
          score += 2.0;
        } else {
          score -= 0.2;
        }
        final diff = (len - 6).abs();
        score -= 0.05 * diff * diff;
        final total = best[s] + score;
        if (total > best[e]) {
          best[e] = total;
          prev[e] = s;
        }
      }
    }
    if (best[n] <= neg / 2) return null;
    final groups = <List<PhotoItem>>[];
    var cur = n;
    while (cur > 0) {
      final s = prev[cur];
      if (s < 0) return null;
      groups.add(photos.sublist(s, cur));
      cur = s;
    }
    return groups.reversed.toList();
  }

  /// 不足 3 张的“套装”通常是误检边界拆出来的碎片（正常每套 3~6 张），
  /// 按顺序并回前一套（最前面则并入下一套），避免一套书被切碎或连环错位。
  static List<List<PhotoItem>> _mergeTinyGroups(List<List<PhotoItem>> groups) {
    if (groups.length <= 1) return groups;
    final result = <List<PhotoItem>>[];
    for (final group in groups) {
      final merged = List<PhotoItem>.from(group);
      if (merged.length < 3 && result.isNotEmpty) {
        result.last.addAll(merged);
      } else {
        result.add(merged);
      }
    }
    if (result.isNotEmpty && result.first.length < 3 && result.length > 1) {
      final tiny = result.removeAt(0);
      result.first.insertAll(0, tiny);
    }
    return result;
  }

  /// 相邻两小组合计 ≤8 张、且前一组合不含 ISBN 时，多半是同一套被误检的“合影”从中间拆开，
  /// 合并回一套（不限制单套至少 4 张，用户允许 4 张一套）。
  static List<List<PhotoItem>> _mergeSplitWithinSet(List<List<PhotoItem>> groups) {
    if (groups.length <= 1) return groups;
    final out = <List<PhotoItem>>[];
    for (final g in groups) {
      if (out.isNotEmpty) {
        final prev = out.last;
        final prevHasIsbn = prev.any(isIsbnMarker);
        if (!prevHasIsbn && prev.length + g.length <= 8) {
          out[out.length - 1] = [...prev, ...g];
          continue;
        }
      }
      out.add(List<PhotoItem>.from(g));
    }
    return out;
  }

  /// 兜底：某一组异常长（>10 张，正常一套 3~8 张）时，多半是漏检了下一套的整体照，
  /// 从中间位置拆成两套，避免相邻两套被合并成一套。
  static List<List<PhotoItem>> _splitLongGroups(List<List<PhotoItem>> groups) {
    const maxLen = 10;
    final out = <List<PhotoItem>>[];
    for (final group in groups) {
      var current = List<PhotoItem>.from(group);
      while (current.length > maxLen) {
        final cut = (current.length / 2).round();
        if (cut < 3 || current.length - cut < 3) break;
        out.add(current.sublist(0, cut));
        current = current.sublist(cut);
      }
      out.add(current);
    }
    return out;
  }

  static List<PhotoGroup> _groupByPrefix(List<PhotoItem> photos) {
    final grouped = <String, List<PhotoItem>>{};
    final order = <String>[];
    final hints = <String, String>{};
    var unknown = 0;
    for (final photo in photos) {
      final prefix = filenamePrefix(photo.name);
      String key;
      String titleHint;
      if (prefix != null) {
        key = 'prefix:$prefix';
        titleHint = prefix;
      } else {
        unknown += 1;
        key = 'photo:${photo.id}';
        titleHint = '待确认套装 $unknown';
      }
      if (!grouped.containsKey(key)) {
        grouped[key] = [];
        order.add(key);
        hints[key] = titleHint;
      }
      grouped[key]!.add(photo);
    }
    return order
        .map((key) => PhotoGroup(key: key, titleHint: hints[key]!, photos: grouped[key]!))
        .toList();
  }

  static int actualCountOf(PhotoGroup group) {
    final sequential = group.key.startsWith('seq:');
    final real = group.photos.where((p) {
      if (p.isIsbnPage || isIsbnPageName(p.name)) return false;
      if (sequential && p.isbn != null && isValidIsbn13(p.isbn!)) return false;
      return true;
    }).length;
    return real == 0 ? 1 : real;
  }

  /// 从封面/整体照 OCR 文本中提取册数：
  /// - 支持阿拉伯数字与中文数字（全套三本 / 共十二册）；
  /// - 对“全套/共/套装”等强提示加权投票，避免内页“第3本”等误命中；
  /// - 无强提示时才使用弱匹配，并排除页码/价格等噪声。
  static int? extractCountFromTexts(Iterable<String> texts) {
    final strongVotes = <int, double>{};
    final weakVotes = <int, double>{};
    final strongHits = <int, int>{};
    final weakHits = <int, int>{};
    var anyStrong = false;

    void addVote(int n, double weight, {required bool strong}) {
      if (n < 1 || n > 100) return;
      if (strong) {
        anyStrong = true;
        strongVotes[n] = (strongVotes[n] ?? 0) + weight;
        strongHits[n] = (strongHits[n] ?? 0) + 1;
      } else {
        weakVotes[n] = (weakVotes[n] ?? 0) + weight;
        weakHits[n] = (weakHits[n] ?? 0) + 1;
      }
    }

    final strongPatterns = <RegExp>[
      RegExp(r'(?:全套|全|共|总共|合计|总计|套装|系列)\s*(?:共|全)?\s*([0-9]{1,3}|[一二三四五六七八九十两]+)\s*(?:册|本)'),
      RegExp(r'([0-9]{1,3}|[一二三四五六七八九十两]+)\s*(?:册|本)\s*(?:套装|全集|全套|合辑|全)'),
      RegExp(r'(?:套装|全套)\s*[:：]?\s*([0-9]{1,3}|[一二三四五六七八九十两]+)\s*(?:册|本)'),
    ];
    final weakPattern =
        RegExp(r'([0-9]{1,3}|[一二三四五六七八九十两]+)\s*(?:册|本)');
    final noiseLine = RegExp(r'(定价|价格|￥|¥|元|页数|[0-9]+\s*页|开本|印张|字数|版次|印次|出版时间|ISBN|isbn|条码|电话|地址|邮编|每本|每册|其中|之一)');

    void scanLine(String rawLine, {required bool weakAllowed}) {
      final line = _normalizeDigits(rawLine).trim();
      if (line.isEmpty) return;
      var matchedStrongOnLine = false;
      for (final re in strongPatterns) {
        for (final m in re.allMatches(line)) {
          final token = m.group(1) ?? '';
          final n = _parseCountNumber(token);
          if (n != null) {
            addVote(n, 3.0, strong: true);
            matchedStrongOnLine = true;
          }
        }
      }
      if (matchedStrongOnLine || !weakAllowed) return;
      if (noiseLine.hasMatch(line)) return;
      for (final m in weakPattern.allMatches(line)) {
        final token = m.group(1) ?? '';
        final n = _parseCountNumber(token);
        if (n == null) continue;
        var idx = m.start - 1;
        while (idx >= 0 && line[idx].trim().isEmpty) {
          idx -= 1;
        }
        final prev = idx >= 0 ? line[idx] : '';
        if (prev == '第' || prev == '每' || prev == '卷' || prev == '页') continue;
        addVote(n, 1.0, strong: false);
      }
    }

    final all = texts.map((t) => t.replaceAll('\r\n', '\n')).where((t) => t.trim().isNotEmpty).toList();
    for (final text in all) {
      for (final line in text.split('\n')) {
        scanLine(line, weakAllowed: true);
      }
    }
    if (!anyStrong && strongVotes.isEmpty && weakVotes.isEmpty) {
      // OCR 可能把“全 3 册”拆到多行，再对折叠文本兜底
      for (final text in all) {
        scanLine(text.replaceAll('\n', ' '), weakAllowed: true);
      }
    }

    if (anyStrong && strongVotes.isNotEmpty) {
      var best = strongVotes.entries.first;
      for (final e in strongVotes.entries) {
        if (e.value > best.value ||
            (e.value == best.value &&
                (strongHits[e.key] ?? 0) > (strongHits[best.key] ?? 0))) {
          best = e;
        }
      }
      return best.key;
    }
    if (weakVotes.isNotEmpty) {
      var best = weakVotes.entries.first;
      for (final e in weakVotes.entries) {
        if (e.value > best.value ||
            (e.value == best.value && e.key < best.key)) {
          best = e;
        }
      }
      return best.key;
    }
    return null;
  }

  static String _normalizeDigits(String text) {
    final buf = StringBuffer();
    for (final r in text.runes) {
      if (r >= 0xFF10 && r <= 0xFF19) {
        buf.writeCharCode(0x30 + (r - 0xFF10));
      } else {
        buf.writeCharCode(r);
      }
    }
    return buf.toString();
  }

  static int? _parseCountNumber(String token) {
    final t = token.trim();
    if (t.isEmpty) return null;
    final arabic = int.tryParse(t);
    if (arabic != null) return arabic;
    const digits = <String, int>{
      '零': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    var total = 0;
    var current = 0;
    var sawAny = false;
    for (final ch in t.split('')) {
      if (digits.containsKey(ch)) {
        current = digits[ch]!;
        sawAny = true;
      } else if (ch == '十') {
        if (current == 0) current = 1;
        total += current * 10;
        current = 0;
        sawAny = true;
      } else {
        return null;
      }
    }
    if (!sawAny) return null;
    total += current;
    return total > 0 ? total : null;
  }

  /// 从组内各图 OCR 文本里挑出可能的书名/系列名候选（用于无 ISBN 时联网查找）。
  static List<String> titleCandidates(Iterable<String> ocrTexts, {int max = 6}) {
    final noise = RegExp(
      r'(ISBN|isbn|定价|价格|￥|¥|元\b|出版|印刷|开本|印张|字数|版次|版权|条形码|条码|电话|地址|邮编|公众号|监制|责任编辑|译者|翻译|作者[:：]|著[:：]|编[:：]|第\s*[0-9一二三四五六七八九十]+\s*[页册本]|^[0-9\s\-]+$|[0-9]{4,})',
    );
    final scores = <String, double>{};
    final firstSeen = <String, int>{};
    final textList = ocrTexts.map((t) => t.replaceAll('\r\n', '\n')).toList();
    for (var ti = 0; ti < textList.length; ti++) {
      final seenInPhoto = <String>{};
      var order = 0;
      for (final raw in textList[ti].split('\n')) {
        final line = raw
            .replaceAll(RegExp(r'[《》【】\[\]（）()「」『』“”·]'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (line.length < 2 || line.length > 20) continue;
        if (!RegExp(r'[\u4e00-\u9fffA-Za-z]').hasMatch(line)) continue;
        if (noise.hasMatch(line)) continue;
        if (seenInPhoto.contains(line)) continue;
        seenInPhoto.add(line);
        scores[line] = (scores[line] ?? 0) + 5.0 + (ti == 0 ? 2.0 : 0.0) - order * 0.15;
        firstSeen[line] ??= ti * 100 + order;
        order += 1;
      }
    }
    final list = scores.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        if (c != 0) return c;
        return (firstSeen[a.key] ?? 0).compareTo(firstSeen[b.key] ?? 0);
      });
    return list.take(max).map((e) => e.key).toList();
  }
}
