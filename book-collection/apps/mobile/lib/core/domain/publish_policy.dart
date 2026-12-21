import 'models.dart';

const int defaultPriceCents = 10000;

class PricePolicy {
  static int resolve(int? priceCents) {
    final price = priceCents ?? defaultPriceCents;
    if (price <= 0) {
      throw ArgumentError('价格必须为正整数（单位分）');
    }
    return price;
  }
}

class PublishModePolicy {
  static PublishMode resolve([bool? _]) => PublishMode.xianyuPublishThenDown;

  static bool canPublishToXianyu(PublishMode mode) => true;

  static void assertCanPublish(PublishMode mode) {}
}
