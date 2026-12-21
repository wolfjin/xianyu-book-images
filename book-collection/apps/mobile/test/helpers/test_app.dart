import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:book_collection/core/data/app_controller.dart';
import 'package:book_collection/core/data/local_store.dart';
import 'package:book_collection/core/data/photo_picker.dart';
import 'package:book_collection/core/domain/models.dart';
import 'package:book_collection/core/imaging/image_processor.dart';
import 'package:book_collection/core/imaging/vision_prep.dart';
import 'package:book_collection/core/network/vision_planner.dart';
import 'package:book_collection/core/network/ai_set_info.dart';
import 'package:book_collection/core/domain/description_policy.dart';
import 'package:book_collection/core/network/ai_connection.dart';
import 'package:book_collection/core/network/ai_count.dart';
import 'package:book_collection/core/network/ai_description.dart';
import 'package:book_collection/core/network/ai_grouping.dart';
import 'package:book_collection/core/network/api_exception.dart';
import 'package:book_collection/core/network/image_host.dart';
import 'package:book_collection/core/network/isbn_lookup.dart';
import 'package:book_collection/core/network/xianyu_client.dart';
import 'package:book_collection/core/ocr/isbn_recognizer.dart';
import 'package:book_collection/core/ocr/orientation_detector.dart';
import 'package:book_collection/core/platform/image_saver.dart';

final Uint8List kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class FakePhotoPicker implements PhotoPicker {
  FakePhotoPicker(this.photos);
  List<PhotoItem> photos;
  int calls = 0;

  @override
  Future<List<PhotoItem>> pickPhotos() async {
    calls += 1;
    return photos;
  }
}

class FakeImageProcessor implements ImageProcessor, ManualImageEditor, PlannedImageProcessor {
  FakeImageProcessor({this.shouldFail = false, this.multiBookFlags, this.bookCountHints});
  bool shouldFail;
  List<bool>? multiBookFlags;
  List<int?>? bookCountHints;
  int calls = 0;
  int editCalls = 0;
  int? lastEditRotationDelta;
  List<double>? lastEditCrop;
  double? lastEditGamma;
  final List<int?> rotations = [];
  final List<int?> plannedRotations = [];
  final List<NormalizedCrop?> plannedCrops = [];

  @override
  Future<ProcessedImage> processPlanned(
    Uint8List bytes, {
    int? forcedRotationDeg,
    NormalizedCrop? crop,
  }) async {
    plannedRotations.add(forcedRotationDeg);
    plannedCrops.add(crop);
    return process(bytes, forcedRotationDeg: forcedRotationDeg);
  }

  @override
  Future<ProcessedImage> editImage({
    required Uint8List bytes,
    int rotationDeltaDeg = 0,
    double cropLeft = 0,
    double cropTop = 0,
    double cropRight = 1,
    double cropBottom = 1,
    double gamma = 1.0,
  }) async {
    editCalls += 1;
    lastEditRotationDelta = rotationDeltaDeg;
    lastEditCrop = [cropLeft, cropTop, cropRight, cropBottom];
    lastEditGamma = gamma;
    return ProcessedImage(
      bytes: kTinyPng,
      width: 100,
      height: 140,
      rotationDeg: ((rotationDeltaDeg % 360) + 360) % 360,
      gamma: gamma,
    );
  }

  @override
  Future<ProcessedImage> process(Uint8List bytes, {int? forcedRotationDeg}) async {
    final idx = calls;
    calls += 1;
    rotations.add(forcedRotationDeg);
    if (shouldFail) throw Exception('decode failed');
    final multi = multiBookFlags != null && idx < multiBookFlags!.length && multiBookFlags![idx];
    final count = bookCountHints != null && idx < bookCountHints!.length ? bookCountHints![idx] : null;
    return ProcessedImage(
      bytes: kTinyPng,
      width: 100,
      height: 140,
      rotationDeg: forcedRotationDeg ?? 0,
      gamma: 1.03,
      multiBookHint: multi,
      bookCountHint: count,
    );
  }
}

class FakeImageSaver implements ImageSaver {
  final List<String> filenames = [];
  final List<int> sizes = [];
  bool fail = false;
  String location = 'Pictures/书集';

  @override
  Future<String> saveImage({required Uint8List bytes, required String filename}) async {
    if (fail) throw Exception('mock save failed');
    filenames.add(filename);
    sizes.add(bytes.length);
    return '$location/$filename';
  }
}

class FakeSetInfoEnricher implements SetInfoEnricher {
  FakeSetInfoEnricher({this.builder, this.fail = false});
  SetInfoResult Function(BookSetCandidate set)? builder;
  bool fail;
  int calls = 0;
  String? lastOcrText;
  List<VisionImageInput>? lastPhotos;

  @override
  Future<SetInfoResult> enrich({
    required BookSetCandidate set,
    required String ocrText,
    required List<VisionImageInput> photos,
  }) async {
    calls += 1;
    lastOcrText = ocrText;
    lastPhotos = photos;
    if (fail) throw ApiException('mock set info failed', code: 'AI_ERROR');
    if (builder != null) return builder!(set);
    const title = '新系列';
    return SetInfoResult(
      title: title,
      author: '新作者',
      publisher: '新出版社',
      ageRange: '4-8',
      description: DescriptionPolicy.generateTemplate(
        title: title,
        actualCount: set.actualCount,
        author: '新作者',
        publisher: '新出版社',
        ageRange: '4-8',
      ),
    );
  }
}

class FakeVisionPlanner implements VisionPlanner {
  FakeVisionPlanner({
    this.rotationDeg = 0,
    this.crop = const NormalizedCrop(0.1, 0.1, 0.9, 0.9),
    this.corrections = const [],
    this.groups,
    this.failPlan = false,
    this.failGroup = false,
  });
  int rotationDeg;
  NormalizedCrop crop;
  List<int> corrections;
  List<List<int>>? groups;
  bool failPlan;
  bool failGroup;
  int planCalls = 0;
  int verifyCalls = 0;
  int groupCalls = 0;
  int _verifyIndex = 0;
  List<VisionImageInput>? lastGroupInputs;

  @override
  Future<VisionPhotoPlan> planPhoto(Uint8List originalBytes) async {
    planCalls += 1;
    if (failPlan) throw ApiException('mock vision plan failed', code: 'AI_ERROR');
    return VisionPhotoPlan(rotationDeg: rotationDeg, crop: crop);
  }

  @override
  Future<int> verifyUpright(Uint8List processedBytes) async {
    verifyCalls += 1;
    final i = _verifyIndex++;
    if (i < corrections.length) return corrections[i];
    return 0;
  }

  @override
  Future<List<List<int>>> groupPhotos(List<VisionImageInput> photos) async {
    groupCalls += 1;
    lastGroupInputs = photos;
    if (failGroup) throw ApiException('mock vision group failed', code: 'AI_ERROR');
    return groups ?? [List<int>.generate(photos.length, (i) => i)];
  }
}

class FakeOrientationDetector implements ImageOrientationDetector {
  FakeOrientationDetector([this.result]);
  int? result;
  int calls = 0;

  @override
  Future<int?> detect(Uint8List bytes) async {
    calls += 1;
    return result;
  }
}

class FakeIsbnRecognizer implements IsbnRecognizer {
  FakeIsbnRecognizer(this.results);
  final Map<String, IsbnRecognitionResult> results;
  int calls = 0;

  @override
  Future<IsbnRecognitionResult> recognize(PhotoItem photo) async {
    calls += 1;
    return results[photo.name] ?? const IsbnRecognitionResult();
  }
}

/// 24 张 5 套 fixtures（2/2/8/4/8），第一张返回本地识别 ISBN。
List<PhotoItem> buildFiveSetPhotos() {
  final specs = <(String, String, int)>[
    ('儿童五步学画', '9787539472072', 2),
    ('14只老鼠', '9787544812368', 2),
    ('可爱的数学', '9787510153969', 8),
    ('幸福树系列', '9787509409688', 4),
    ('十堂生命教育课', '9787537668064', 8),
  ];
  final photos = <PhotoItem>[];
  var i = 0;
  for (final s in specs) {
    for (var n = 1; n <= s.$3; n++) {
      i += 1;
      photos.add(PhotoItem(
        id: 'p$i',
        name: '${s.$1}_$n.png',
        path: '/tmp/${s.$1}_$n.png',
        bytes: kTinyPng,
      ));
    }
  }
  return photos;
}

Map<String, IsbnRecognitionResult> fiveSetRecognizerResults() {
  return {
    '儿童五步学画_1.png': const IsbnRecognitionResult(isbn: '9787539472072'),
    '14只老鼠_1.png': const IsbnRecognitionResult(isbn: '9787544812368'),
    '可爱的数学_1.png': const IsbnRecognitionResult(isbn: '9787510153969'),
    '幸福树系列_1.png': const IsbnRecognitionResult(isbn: '9787509409688'),
    '十堂生命教育课_1.png': const IsbnRecognitionResult(isbn: '9787537668064'),
  };
}

class FakeProduct {
  FakeProduct(this.id);
  final String id;
  int productStatus = 21;
  int? publishStatus = 2;
  int? targetStatus;
  int? targetPublishStatus;
  int remainingPolls = 0;
  String itemId = 'item';
}

class FakeXianyuApi implements XianyuApi {
  List<XianyuShopInfo> shops = const [
    XianyuShopInfo(userName: 'xy_test_shop', shopName: '小金子的小铺子'),
  ];
  bool failListShops = false;
  int listShopsCalls = 0;
  bool failCreate = false;
  bool publishStuck = false;
  bool downShelfStuck = false;
  int publishDetailDelay = 0;
  int downShelfDetailDelay = 0;
  int detailFailuresRemaining = 0;
  int createProductCalls = 0;
  int publishCalls = 0;
  int downShelfCalls = 0;
  int detailCalls = 0;
  final List<Map<String, dynamic>> createPayloads = [];
  final Map<String, FakeProduct> products = {};
  int _seq = 0;

  @override
  Future<List<XianyuShopInfo>> listAuthorizedShops() async {
    listShopsCalls += 1;
    if (failListShops) throw ApiException('mock xianyu auth failed', code: 'GOOFISH_ERROR');
    return shops;
  }

  @override
  Future<String> createProduct(Map<String, dynamic> payload) async {
    createProductCalls += 1;
    if (failCreate) throw ApiException('mock create failed', code: 'GOOFISH_ERROR');
    final id = 'P-${++_seq}';
    products[id] = FakeProduct(id);
    createPayloads.add(payload);
    return id;
  }

  @override
  Future<void> editProduct(Map<String, dynamic> payload) async {}

  @override
  Future<void> publishProduct(String productId, List<String> userNames) async {
    publishCalls += 1;
    final p = products[productId]!;
    p.targetStatus = 22;
    p.targetPublishStatus = 3;
    p.remainingPolls = publishStuck ? 9999 : publishDetailDelay;
    if (p.remainingPolls == 0) {
      p.productStatus = 22;
      p.publishStatus = 3;
    }
  }

  @override
  Future<void> downShelfProduct(String productId) async {
    downShelfCalls += 1;
    final p = products[productId]!;
    p.targetStatus = 31;
    p.targetPublishStatus = 4;
    p.remainingPolls = downShelfStuck ? 9999 : downShelfDetailDelay;
    if (p.remainingPolls == 0) {
      p.productStatus = 31;
      p.publishStatus = 4;
    }
  }

  @override
  Future<XianyuProductDetail> getProductDetail(String productId) async {
    detailCalls += 1;
    if (detailFailuresRemaining > 0) {
      detailFailuresRemaining -= 1;
      throw ApiException('mock detail transient failure', code: 'NETWORK_ERROR');
    }
    final p = products[productId]!;
    if (p.targetStatus != null && p.remainingPolls > 0) {
      p.remainingPolls -= 1;
      if (p.remainingPolls <= 0) {
        p.productStatus = p.targetStatus!;
        p.publishStatus = p.targetPublishStatus ?? p.publishStatus;
        p.targetStatus = null;
      }
    }
    return XianyuProductDetail(
      productStatus: p.productStatus,
      publishStatus: p.publishStatus,
      itemId: p.itemId,
    );
  }
}

class FakeImageHost implements ImageHosting, ImageHostConnectionTester {
  int uploadCalls = 0;
  int deleteCalls = 0;
  int testCalls = 0;
  int waitCalls = 0;
  bool fail = false;
  bool failTest = false;
  bool failDelete = false;
  bool failWait = false;
  final List<int> uploadSizes = [];
  final List<String> deletedUrls = [];
  final List<String> waitedUrls = [];
  final Map<String, String> urlRewrites = {};

  @override
  Future<String> upload({required Uint8List bytes, required String filename}) async {
    uploadCalls += 1;
    uploadSizes.add(bytes.length);
    if (fail) throw ApiException('mock image host failed', code: 'IMAGE_HOST_ERROR');
    return 'https://fake.cdn/${uploadCalls}_${filename.replaceAll(' ', '_')}.jpg';
  }

  @override
  Future<void> deleteByUrl(String url) async {
    deleteCalls += 1;
    if (failDelete) throw ApiException('mock delete failed', code: 'IMAGE_HOST_ERROR');
    deletedUrls.add(url);
  }

  @override
  Future<String> waitUntilAvailable(String url) async {
    waitCalls += 1;
    waitedUrls.add(url);
    if (failWait) throw ApiException('mock image cdn unavailable', code: 'IMAGE_HOST_ERROR');
    return urlRewrites[url] ?? url;
  }

  @override
  Future<void> testConnection() async {
    testCalls += 1;
    if (failTest) throw ApiException('mock github auth failed', code: 'IMAGE_HOST_ERROR');
  }
}

class FakeAiConnectionTester implements AiConnectionTester {
  int calls = 0;
  bool fail = false;
  String? lastModel;

  @override
  Future<void> testConnection({
    required String baseUrl,
    required String apiKey,
    required String model,
  }) async {
    calls += 1;
    lastModel = model;
    if (fail) throw ApiException('mock ai failed', code: 'AI_ERROR');
  }
}

class FakeDescriptionOptimizer implements DescriptionOptimizer {
  FakeDescriptionOptimizer({this.valid = true});
  bool valid;
  int calls = 0;

  @override
  Future<String> optimize({required BookSetCandidate set, required String ocrText}) async {
    calls += 1;
    if (!valid) {
      return '【书名】${set.title} 描述不符合规则';
    }
    final cleanTitle = DescriptionPolicy.cleanTitle(set.title);
    final series = cleanTitle.endsWith('系列') ? cleanTitle : '$cleanTitle系列';
    return '$series共${set.actualCount}本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter';
  }
}

class FakeBookCountEstimator implements BookCountEstimator {
  FakeBookCountEstimator(this.count);
  int? count;
  int calls = 0;
  List<String>? lastOcrTexts;

  @override
  Future<int?> estimate({
    required List<String> photoOcrTexts,
    required int fallbackPhotoCount,
  }) async {
    calls += 1;
    lastOcrTexts = photoOcrTexts;
    return count;
  }
}

class FakeGroupingOptimizer implements GroupingOptimizer {
  FakeGroupingOptimizer(this.sets);
  List<List<int>> sets;
  int calls = 0;

  @override
  Future<List<List<int>>> group(List<GroupingPhotoInfo> photos) async {
    calls += 1;
    return sets;
  }
}

class FakeIsbnLookup implements IsbnLookup {
  FakeIsbnLookup({this.candidates = const [], this.fail = false});
  List<IsbnCandidate> candidates;
  bool fail;
  int lookupCalls = 0;

  @override
  Future<List<IsbnCandidate>> lookup({
    String? ocrText,
    String? title,
    String? author,
    String? publisher,
  }) async {
    lookupCalls += 1;
    if (fail) throw ApiException('mock lookup failed', code: 'NETWORK_ERROR');
    return candidates;
  }
}

Future<AppController> buildTestController({
  FakeXianyuApi? xianyu,
  FakeImageHost? imageHost,
  FakeIsbnLookup? lookup,
  FakePhotoPicker? picker,
  FakeIsbnRecognizer? recognizer,
  ImageProcessor? processor,
  MemoryKeyValueStore? store,
  SettingsModel? initialSettings,
  ImageOrientationDetector? orientationDetector,
  DescriptionOptimizer? aiOptimizer,
  GroupingOptimizer? aiGroupingOptimizer,
  IsbnLookup? aiIsbnLookup,
  BookCountEstimator? aiCountEstimator,
  AiConnectionTester? aiConnectionTester,
  SetInfoEnricher? aiSetInfoEnricher,
  VisionPlanner? visionPlanner,
  ImageSaver? imageSaver,
  Directory? processedDir,
}) async {
  final kv = store ?? MemoryKeyValueStore();
  final repo = LocalRepository(kv);
  if (initialSettings != null) {
    await repo.saveSettings(initialSettings);
  }
  final controller = AppController(
    recognizer: recognizer ?? FakeIsbnRecognizer(fiveSetRecognizerResults()),
    processor: processor ?? FakeImageProcessor(),
    localRepo: repo,
    photoPicker: picker ?? FakePhotoPicker(buildFiveSetPhotos()),
    xianyuApi: xianyu ?? FakeXianyuApi(),
    imageHosting: imageHost ?? FakeImageHost(),
    isbnLookup: lookup ?? FakeIsbnLookup(),
    aiIsbnLookup: aiIsbnLookup,
    aiCountEstimator: aiCountEstimator,
    aiConnectionTester: aiConnectionTester,
    aiSetInfoEnricher: aiSetInfoEnricher,
    visionPlanner: visionPlanner,
    imageSaver: imageSaver,
    orientationDetector: orientationDetector ?? FakeOrientationDetector(),
    aiDescriptionOptimizer: aiOptimizer,
    aiGroupingOptimizer: aiGroupingOptimizer,
    processedDir: processedDir,
    pollInterval: const Duration(milliseconds: 1),
    maxPolls: 10,
  );
  await controller.initialize();
  return controller;
}
