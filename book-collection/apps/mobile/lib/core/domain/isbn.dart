String normalizeIsbn(String raw) {
  return raw.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
}

bool isValidIsbn13(String raw) {
  final v = normalizeIsbn(raw);
  if (!RegExp(r'^(978|979)\d{10}$').hasMatch(v)) return false;
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final digit = int.parse(v[i]);
    sum += digit * (i.isEven ? 1 : 3);
  }
  final check = (10 - (sum % 10)) % 10;
  return check == int.parse(v[12]);
}

/// Extract a valid ISBN-13 from arbitrary text (OCR result, barcode payload or filename).
String? extractIsbn(String? text) {
  if (text == null || text.isEmpty) return null;
  final matches = RegExp(r'(?:97[89][\s-]?(?:\d[\s-]?){10})').allMatches(text);
  for (final m in matches) {
    final candidate = normalizeIsbn(m.group(0) ?? '');
    if (isValidIsbn13(candidate)) return candidate;
  }
  final plain = normalizeIsbn(text);
  if (isValidIsbn13(plain)) return plain;
  return null;
}

final RegExp _isbnLikePattern = RegExp(
  r'ISBN|isbn|条码|条形码|定价\s*[:：]?\s*[¥￥]?\s*\d|97[89][\d\s-]{5,}',
  caseSensitive: false,
);

/// 没有识别出有效 ISBN，但画面/OCR 仍明显像 ISBN 条码页（含 ISBN 字样、条码、定价等）。
bool isIsbnLikeText(String? text) {
  if (text == null || text.trim().isEmpty) return false;
  return _isbnLikePattern.hasMatch(text);
}
