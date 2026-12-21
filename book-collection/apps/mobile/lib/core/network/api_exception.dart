class ApiException implements Exception {
  ApiException(this.message, {this.code = 'API_ERROR', this.statusCode = 0});
  final String message;
  final String code;
  final int statusCode;

  @override
  String toString() => 'ApiException($statusCode $code): $message';
}
