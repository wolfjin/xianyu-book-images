const String shippingFooter =
    '非偏远地区包邮，支持北京自提，售出不退，喜欢直接拍，细节图可发～';

const String descriptionBodyTemplate =
    '插图精美，故事生动有趣，亲子共读很合适。内页干净，无涂画破损，保存很好。';

class DescriptionPolicy {
  static List<String> validate({
    required String description,
    required int actualCount,
  }) {
    final errors = <String>[];
    final text = description.replaceAll('\r\n', '\n').trim();

    if (text.length < 20) errors.add('描述内容过短');
    if (text.contains('全套')) errors.add('描述不要使用“全套”表述，请改用“xx系列共N本”');
    if (text.contains('本套包含')) errors.add('描述不要包含书名列举段落');

    if (RegExp(r'【\s*(书名|出版社|作者|ISBN编码|ISBN|条码)\s*】', caseSensitive: false).hasMatch(text)) {
      errors.add('描述正文不能包含【书名】【出版社】【作者】【ISBN编码】等结构化字段');
    }

    final footerNeedle = '\n\n$shippingFooter';
    if (!text.endsWith(footerNeedle)) {
      errors.add('物流售后段必须与正文之间空一行，并使用固定文案');
    }

    final counts = <int>{};
    for (final re in [RegExp(r'(\d+)\s*册'), RegExp(r'(\d+)\s*本')]) {
      for (final m in re.allMatches(text)) {
        counts.add(int.parse(m.group(1)!));
      }
    }
    if (counts.isEmpty) {
      errors.add('描述必须写明套装册数');
    }
    for (final c in counts) {
      if (c != actualCount) {
        errors.add('描述中的册数（$c）与图片实际册数（$actualCount）不一致');
      }
    }
    if (!text.contains('插图精美，故事生动有趣，亲子共读很合适。')) {
      errors.add('描述需按固定格式包含“插图精美，故事生动有趣，亲子共读很合适。”');
    }
    if (!text.contains('内页干净，无涂画破损，保存很好。')) {
      errors.add('描述需按固定格式包含“内页干净，无涂画破损，保存很好。”');
    }
    return errors;
  }

  static bool isValid({required String description, required int actualCount}) {
    return validate(description: description, actualCount: actualCount).isEmpty;
  }

  static String cleanTitle(String title) {
    return title
        .replaceAll('《', '')
        .replaceAll('》', '')
        .replaceAll(RegExp(r'[（(]\s*(?:全|共|全套)?\s*[0-9一二三四五六七八九十两]+\s*[册本]\s*[）)]'), '')
        .replaceAll(RegExp(r'\s*[（(]\s*套装\s*[)）]'), '')
        .trim();
  }

  static String generateTemplate({
    required String title,
    required int actualCount,
    String? author,
    String? publisher,
    String? ageRange,
    String? conditionNote,
  }) {
    final cleanTitle = cleanTitleOf(title);
    final seriesLabel = cleanTitle.endsWith('系列') ? cleanTitle : '$cleanTitle系列';
    final publisherPart = (publisher != null && publisher.trim().isNotEmpty)
        ? '${publisher.trim()}正版'
        : '中文正版';
    final authorPart = (author != null && author.trim().isNotEmpty)
        ? '${author.trim()}经典作品'
        : '经典儿童读物';
    final ageText = formatAgeRange(ageRange);
    final intro = '$seriesLabel共$actualCount本，$publisherPart，$authorPart，适合$ageText岁小朋友阅读。';
    return '$intro\n$descriptionBodyTemplate\n\n$shippingFooter';
  }

  /// 去掉描述最前面单独一行的商品标题（例如模型/旧数据把标题另起一行），保留正文第一句。
  static String stripLeadingTitleLine(String title, String description) {
    final text = description.replaceAll('\r\n', '\n').trim();
    final cleanTitleText = cleanTitle(title).trim();
    if (text.isEmpty || cleanTitleText.isEmpty) return text;
    final lines = text.split('\n');
    if (lines.length <= 1) return text;
    var first = lines.first.trim();
    first = first.replaceAll(RegExp(r'^(商品标题|标题|商品名称)\s*[：:]\s*'), '');
    first = first.replaceAll(RegExp(r'^[《【\[]+|[》】\]]+$'), '').trim();
    if (first == cleanTitleText || first == title.trim()) {
      return lines.skip(1).join('\n').trimLeft();
    }
    return text;
  }

  static String formatAgeRange(String? raw) {
    if (raw == null) return '3-9';
    final match = RegExp(r'^\s*(\d{1,2})\s*[-~至到]\s*(\d{1,2})\s*$').firstMatch(raw);
    if (match != null) {
      final a = int.parse(match.group(1)!);
      final b = int.parse(match.group(2)!);
      if (a >= 0 && b >= a && b <= 18) return '$a-$b';
    }
    return '3-9';
  }

  static String cleanTitleOf(String title) => cleanTitle(title);
}
