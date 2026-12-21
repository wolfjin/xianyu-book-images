// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import '../domain/description_policy.dart';
import '../domain/models.dart';
import 'api_exception.dart';

const String goofishBaseUrl = 'https://open.goofish.pro';
const int xianyuCategoryId = 4;
const String xianyuChannelCatId = '4c49139fe1b6ae4aac899d2620c5df2b';
const String xianyuCategoryName = '童书育儿';
const int xianyuDefaultPriceCents = 10000;
const List<Map<String, String>> xianyuDefaultChannelPv = [
  {
    'property_id': '3b9f06b2bccead76',
    'property_name': '成色',
    'value_id': '4f858720106d90f05c48684c884f5b6f',
    'value_name': '全新',
  },
  {
    'property_id': '366a49301a9ab1bb267e0a01017d9f44',
    'property_name': '国家/地区',
    'value_id': '509111415a582104f70fc03831e29615',
    'value_name': '中国大陆',
  },
  {
    'property_id': 'c50e3ee049af0870',
    'property_name': '适用年龄',
    'value_id': '8a72a2fc1cd242c47b66b819840ea3eb',
    'value_name': '3-6周岁',
  },
];

class XianyuConfig {
  const XianyuConfig({
    required this.appKey,
    required this.appSecret,
    required this.shopUserName,
    this.baseUrl = goofishBaseUrl,
  });

  final String appKey;
  final String appSecret;
  final String shopUserName;
  final String baseUrl;
}

class XianyuShopInfo {
  const XianyuShopInfo({
    required this.userName,
    required this.shopName,
    this.userNick = '',
    this.authorizeId = '',
  });

  final String userName;
  final String shopName;
  final String userNick;
  final String authorizeId;
}

class XianyuProductDetail {
  const XianyuProductDetail({
    required this.productStatus,
    this.publishStatus,
    this.itemId,
  });

  final int productStatus;
  final int? publishStatus;
  final String? itemId;
}

abstract class XianyuApi {
  Future<List<XianyuShopInfo>> listAuthorizedShops();
  Future<String> createProduct(Map<String, dynamic> payload);
  Future<void> editProduct(Map<String, dynamic> payload);
  Future<void> publishProduct(String productId, List<String> userNames);
  Future<void> downShelfProduct(String productId);
  Future<XianyuProductDetail> getProductDetail(String productId);
}

class XianyuDirectClient implements XianyuApi {
  XianyuDirectClient({
    required XianyuConfig config,
    http.Client? client,
    DateTime Function()? now,
    String? baseUrl,
  })  : config = config,
        _client = client ?? http.Client(),
        _now = now ?? DateTime.now,
        _baseUrl = (baseUrl ?? config.baseUrl).replaceAll(RegExp(r'/+$'), '');

  final XianyuConfig config;
  final http.Client _client;
  final DateTime Function() _now;
  final String _baseUrl;

  static String md5Hex(String input) => md5.convert(utf8.encode(input)).toString();

  static String buildSign(String appKey, String appSecret, String bodyString, String timestamp) {
    return md5Hex('$appKey,${md5Hex(bodyString)},$timestamp,$appSecret');
  }

  /// 闲管家对 product_id 做强类型校验，接口返回的是数字，请求时必须传数字。
  static Object _productIdValue(String productId) {
    return int.tryParse(productId.trim()) ?? productId;
  }

  Future<Map<String, dynamic>> _call(String path, Map<String, dynamic> body) async {
    if (config.appKey.isEmpty || config.appSecret.isEmpty) {
      throw ApiException('未配置闲管家 AppKey/AppSecret，请到设置页填写', code: 'NOT_CONFIGURED');
    }
    final bodyString = jsonEncode(body);
    final timestamp = (_now().millisecondsSinceEpoch ~/ 1000).toString();
    final sign = buildSign(config.appKey, config.appSecret, bodyString, timestamp);
    final uri = Uri.parse(
      '$_baseUrl$path?appid=${Uri.encodeQueryComponent(config.appKey)}&timestamp=$timestamp&sign=$sign',
    );
    http.Response response;
    try {
      response = await _client
          .post(uri, headers: {'Content-Type': 'application/json'}, body: bodyString)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiException('闲管家请求超时，请检查网络后重试', code: 'TIMEOUT', statusCode: 408);
    } catch (e) {
      throw ApiException('闲管家网络连接失败：$e', code: 'NETWORK_ERROR');
    }
    Map<String, dynamic> parsed = {};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) parsed = decoded;
    } catch (_) {
      throw ApiException('闲管家返回非 JSON（HTTP ${response.statusCode}）', code: 'GOOFISH_ERROR', statusCode: response.statusCode);
    }
    final code = parsed['code'];
    final ok = response.statusCode >= 200 &&
        response.statusCode < 300 &&
        (code == 0 || code == 200 || code == '0' || code == '200');
    if (!ok) {
      throw ApiException(
        '闲管家错误：${parsed['msg'] ?? 'HTTP ${response.statusCode}'}',
        code: 'GOOFISH_ERROR',
        statusCode: response.statusCode,
      );
    }
    final data = parsed['data'];
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  @override
  Future<List<XianyuShopInfo>> listAuthorizedShops() async {
    final data = await _call('/api/open/user/authorize/list', {});
    final rawList = data['list'];
    final list = rawList is List ? rawList : const [];
    final shops = <XianyuShopInfo>[];
    for (final item in list) {
      if (item is! Map) continue;
      final userName = item['user_name']?.toString().trim() ?? '';
      if (userName.isEmpty) continue;
      final shopName = item['shop_name']?.toString().trim() ?? '';
      shops.add(XianyuShopInfo(
        userName: userName,
        shopName: shopName.isEmpty ? userName : shopName,
        userNick: item['user_nick']?.toString() ?? '',
        authorizeId: item['authorize_id']?.toString() ?? '',
      ));
    }
    return shops;
  }

  @override
  Future<String> createProduct(Map<String, dynamic> payload) async {
    final data = await _call('/api/open/product/create', payload);
    final id = data['product_id'];
    if (id == null || '$id'.isEmpty) {
      throw ApiException('闲管家创建商品未返回 product_id', code: 'GOOFISH_ERROR');
    }
    return '$id';
  }

  @override
  Future<void> editProduct(Map<String, dynamic> payload) async {
    await _call('/api/open/product/edit', payload);
  }

  @override
  Future<void> publishProduct(String productId, List<String> userNames) async {
    await _call('/api/open/product/publish', {
      'product_id': _productIdValue(productId),
      'user_name': userNames,
    });
  }

  @override
  Future<void> downShelfProduct(String productId) async {
    await _call('/api/open/product/downShelf', {'product_id': _productIdValue(productId)});
  }

  @override
  Future<XianyuProductDetail> getProductDetail(String productId) async {
    final data = await _call('/api/open/product/detail', {'product_id': _productIdValue(productId)});
    final shop = (data['publish_shop'] is List && (data['publish_shop'] as List).isNotEmpty)
        ? (data['publish_shop'] as List).first as Map
        : null;
    return XianyuProductDetail(
      productStatus: (data['product_status'] as num?)?.toInt() ?? 0,
      publishStatus: (data['publish_status'] as num?)?.toInt(),
      itemId: shop?['item_id']?.toString(),
    );
  }
}

/// 构造闲管家 product/create 请求体（与之前验证过的字段保持一致）。
Map<String, dynamic> buildXianyuCreatePayload({
  required BookSetCandidate set,
  required List<String> imageUrls,
  required String shopUserName,
}) {
  return {
    'item_biz_type': 2,
    'sp_biz_type': 24,
    'channel_cat_id': xianyuChannelCatId,
    'channel_pv': xianyuDefaultChannelPv,
    'price': set.priceCents,
    'original_price': set.priceCents,
    'express_fee': 0,
    'stock': 1,
    'stuff_status': 100,
    'publish_shop': [
      {
        'images': imageUrls,
        'user_name': shopUserName,
        'province': 110000,
        'city': 110100,
        'district': 110101,
        'title': set.title,
        'content': DescriptionPolicy.stripLeadingTitleLine(set.title, set.description),
        'service_support': '',
      }
    ],
    'book_data': {
      'title': set.title,
      'author': set.author,
      'publisher': set.publisher,
      'isbn': set.isbn,
    },
  };
}
