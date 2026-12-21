import 'dart:typed_data';

enum PublishMode {
  goofishOnly,
  xianyuPublishThenDown;

  static PublishMode fromApi(String? value) {
    return value == 'XIANYU_PUBLISH_THEN_DOWN'
        ? PublishMode.xianyuPublishThenDown
        : PublishMode.goofishOnly;
  }

  String get apiValue => this == PublishMode.xianyuPublishThenDown
      ? 'XIANYU_PUBLISH_THEN_DOWN'
      : 'GOOFISH_ONLY';
}

class SettingsModel {
  const SettingsModel({
    required this.autoPublishToXianyu,
    required this.defaultPriceCents,
    required this.categoryName,
    this.xianyuAppKey = '',
    this.xianyuAppSecret = '',
    this.xianyuShopUserName = '',
    this.xianyuShopName = '',
    this.githubToken = '',
    this.githubRepo = 'wolfjin/xianyu-book-images',
    this.githubBranch = 'main',
    this.aiBaseUrl = '',
    this.aiApiKey = '',
    this.aiModel = '',
  });

  final bool autoPublishToXianyu;
  final int defaultPriceCents;
  final String categoryName;
  final String xianyuAppKey;
  final String xianyuAppSecret;
  final String xianyuShopUserName;
  final String xianyuShopName;
  final String githubToken;
  final String githubRepo;
  final String githubBranch;
  final String aiBaseUrl;
  final String aiApiKey;
  final String aiModel;

  static const defaults = SettingsModel(
    autoPublishToXianyu: false,
    defaultPriceCents: 10000,
    categoryName: '童书育儿',
  );

  bool get isXianyuConfigured =>
      xianyuAppKey.trim().isNotEmpty && xianyuAppSecret.trim().isNotEmpty;

  bool get isImageHostConfigured =>
      githubToken.trim().isNotEmpty && githubRepo.trim().contains('/');

  bool get isAiConfigured =>
      aiBaseUrl.trim().isNotEmpty && aiApiKey.trim().isNotEmpty && aiModel.trim().isNotEmpty;

  SettingsModel copyWith({
    bool? autoPublishToXianyu,
    int? defaultPriceCents,
    String? categoryName,
    String? xianyuAppKey,
    String? xianyuAppSecret,
    String? xianyuShopUserName,
    String? xianyuShopName,
    String? githubToken,
    String? githubRepo,
    String? githubBranch,
    String? aiBaseUrl,
    String? aiApiKey,
    String? aiModel,
  }) {
    return SettingsModel(
      autoPublishToXianyu: autoPublishToXianyu ?? this.autoPublishToXianyu,
      defaultPriceCents: defaultPriceCents ?? this.defaultPriceCents,
      categoryName: categoryName ?? this.categoryName,
      xianyuAppKey: xianyuAppKey ?? this.xianyuAppKey,
      xianyuAppSecret: xianyuAppSecret ?? this.xianyuAppSecret,
      xianyuShopUserName: xianyuShopUserName ?? this.xianyuShopUserName,
      xianyuShopName: xianyuShopName ?? this.xianyuShopName,
      githubToken: githubToken ?? this.githubToken,
      githubRepo: githubRepo ?? this.githubRepo,
      githubBranch: githubBranch ?? this.githubBranch,
      aiBaseUrl: aiBaseUrl ?? this.aiBaseUrl,
      aiApiKey: aiApiKey ?? this.aiApiKey,
      aiModel: aiModel ?? this.aiModel,
    );
  }

  Map<String, dynamic> toJson() => {
        'autoPublishToXianyu': autoPublishToXianyu,
        'defaultPriceCents': defaultPriceCents,
        'categoryName': categoryName,
        'xianyuAppKey': xianyuAppKey,
        'xianyuAppSecret': xianyuAppSecret,
        'xianyuShopUserName': xianyuShopUserName,
        'xianyuShopName': xianyuShopName,
        'githubToken': githubToken,
        'githubRepo': githubRepo,
        'githubBranch': githubBranch,
        'aiBaseUrl': aiBaseUrl,
        'aiApiKey': aiApiKey,
        'aiModel': aiModel,
      };

  factory SettingsModel.fromJson(Map<String, dynamic> json) => SettingsModel(
        autoPublishToXianyu: json['autoPublishToXianyu'] == true,
        defaultPriceCents: (json['defaultPriceCents'] as num?)?.toInt() ?? 10000,
        categoryName: json['categoryName'] as String? ?? '童书育儿',
        xianyuAppKey: json['xianyuAppKey'] as String? ?? '',
        xianyuAppSecret: json['xianyuAppSecret'] as String? ?? '',
        xianyuShopUserName: json['xianyuShopUserName'] as String? ?? '',
        xianyuShopName: json['xianyuShopName'] as String? ?? '',
        githubToken: json['githubToken'] as String? ?? '',
        githubRepo: (json['githubRepo'] as String?)?.trim().isNotEmpty == true
            ? (json['githubRepo'] as String).trim()
            : 'wolfjin/xianyu-book-images',
        githubBranch: (json['githubBranch'] as String?)?.trim().isNotEmpty == true
            ? (json['githubBranch'] as String).trim()
            : 'main',
        aiBaseUrl: json['aiBaseUrl'] as String? ?? '',
        aiApiKey: json['aiApiKey'] as String? ?? '',
        aiModel: json['aiModel'] as String? ?? '',
      );
}

class PhotoItem {
  PhotoItem({
    required this.id,
    required this.name,
    required this.path,
    this.bytes,
    this.processedBytes,
    this.processedPath,
    this.width,
    this.height,
    this.rotationDeg = 0,
    this.isbn,
    this.ocrText,
    this.isIsbnPage = false,
    this.multiBookHint = false,
    this.bookCountHint,
    this.isSetStart = false,
  });

  final String id;
  final String name;
  final String path;
  Uint8List? bytes;
  Uint8List? processedBytes;
  String? processedPath;
  int? width;
  int? height;
  int rotationDeg;
  String? isbn;
  String? ocrText;
  bool isIsbnPage;
  bool multiBookHint;
  int? bookCountHint;
  bool isSetStart;

  PhotoItem copyWith({
    Uint8List? processedBytes,
    String? processedPath,
    int? width,
    int? height,
    int? rotationDeg,
    String? isbn,
    String? ocrText,
    bool? isIsbnPage,
    bool? multiBookHint,
    int? bookCountHint,
    bool? isSetStart,
  }) {
    return PhotoItem(
      id: id,
      name: name,
      path: path,
      bytes: bytes,
      processedBytes: processedBytes ?? this.processedBytes,
      processedPath: processedPath ?? this.processedPath,
      width: width ?? this.width,
      height: height ?? this.height,
      rotationDeg: rotationDeg ?? this.rotationDeg,
      isbn: isbn ?? this.isbn,
      ocrText: ocrText ?? this.ocrText,
      isIsbnPage: isIsbnPage ?? this.isIsbnPage,
      multiBookHint: multiBookHint ?? this.multiBookHint,
      bookCountHint: bookCountHint ?? this.bookCountHint,
      isSetStart: isSetStart ?? this.isSetStart,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'path': path,
        if (processedPath != null) 'processedPath': processedPath,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        'rotationDeg': rotationDeg,
        if (isbn != null) 'isbn': isbn,
        if (ocrText != null) 'ocrText': ocrText,
        'isIsbnPage': isIsbnPage,
        'multiBookHint': multiBookHint,
        if (bookCountHint != null) 'bookCountHint': bookCountHint,
        'isSetStart': isSetStart,
      };

  factory PhotoItem.fromJson(Map<String, dynamic> json) => PhotoItem(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        processedPath: json['processedPath'] as String?,
        width: (json['width'] as num?)?.toInt(),
        height: (json['height'] as num?)?.toInt(),
        rotationDeg: (json['rotationDeg'] as num?)?.toInt() ?? 0,
        isbn: json['isbn'] as String?,
        ocrText: json['ocrText'] as String?,
        isIsbnPage: json['isIsbnPage'] == true,
        multiBookHint: json['multiBookHint'] == true,
        bookCountHint: (json['bookCountHint'] as num?)?.toInt(),
        isSetStart: json['isSetStart'] == true,
      );
}

class BookSetCandidate {
  BookSetCandidate({
    required this.id,
    required this.title,
    required this.isbn,
    required this.actualCount,
    required this.author,
    required this.publisher,
    required this.description,
    required this.photos,
    this.isbnPending = false,
    this.isbnSource,
    this.ageRange = '',
  });

  final String id;
  String title;
  String isbn;
  int actualCount;
  String author;
  String publisher;
  String description;
  final List<PhotoItem> photos;
  bool isbnPending;
  String? isbnSource;
  String ageRange;

  int get priceCents => 10000;

  BookSetCandidate copyWith({
    String? title,
    String? isbn,
    int? actualCount,
    String? author,
    String? publisher,
    String? description,
    bool? isbnPending,
    String? isbnSource,
    String? ageRange,
    List<PhotoItem>? photos,
  }) {
    return BookSetCandidate(
      id: id,
      title: title ?? this.title,
      isbn: isbn ?? this.isbn,
      actualCount: actualCount ?? this.actualCount,
      author: author ?? this.author,
      publisher: publisher ?? this.publisher,
      description: description ?? this.description,
      photos: photos ?? this.photos,
      isbnPending: isbnPending ?? this.isbnPending,
      isbnSource: isbnSource ?? this.isbnSource,
      ageRange: ageRange ?? this.ageRange,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'isbn': isbn,
        'actualCount': actualCount,
        'author': author,
        'publisher': publisher,
        'description': description,
        'isbnPending': isbnPending,
        if (isbnSource != null) 'isbnSource': isbnSource,
        if (ageRange.isNotEmpty) 'ageRange': ageRange,
        'photos': photos.map((p) => p.toJson()).toList(),
      };

  factory BookSetCandidate.fromJson(Map<String, dynamic> json) => BookSetCandidate(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        isbn: json['isbn'] as String? ?? '',
        actualCount: (json['actualCount'] as num?)?.toInt() ?? 1,
        author: json['author'] as String? ?? '',
        publisher: json['publisher'] as String? ?? '',
        description: json['description'] as String? ?? '',
        photos: (json['photos'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => PhotoItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        isbnPending: json['isbnPending'] == true,
        isbnSource: json['isbnSource'] as String?,
        ageRange: json['ageRange'] as String? ?? '',
      );
}

enum ListingStage {
  pending,
  saving,
  saved,
  publishing,
  onSale,
  downShelving,
  downShelved,
  failed,
}

ListingStage listingStageFromServer(String? status) {
  switch (status) {
    case 'SAVED_UNPUBLISHED':
      return ListingStage.saved;
    case 'PUBLISHING':
      return ListingStage.publishing;
    case 'ON_SALE':
      return ListingStage.onSale;
    case 'DOWN_SHELVING':
      return ListingStage.downShelving;
    case 'DOWN_SHELVED':
      return ListingStage.downShelved;
    case 'FAILED_PUBLISH':
    case 'FAILED_DOWN_SHELF':
      return ListingStage.failed;
    default:
      return ListingStage.saving;
  }
}

class ListingProgress {
  ListingProgress({
    required this.setId,
    required this.title,
    this.stage = ListingStage.pending,
    this.meta = '等待处理',
    this.pillLabel = '待处理',
    this.error,
  });

  final String setId;
  final String title;
  ListingStage stage;
  String meta;
  String pillLabel;
  String? error;

  bool get isTerminalSuccess =>
      stage == ListingStage.saved || stage == ListingStage.downShelved;
}

class TaskRecord {
  TaskRecord({
    required this.id,
    required this.title,
    required this.photoCount,
    required this.setCount,
    required this.publishMode,
    required this.statusText,
    required this.createdAt,
    required this.success,
    this.sets = const [],
    this.succeededSetIds = const [],
    this.isDraft = false,
  });

  final String id;
  final String title;
  final int photoCount;
  final int setCount;
  final PublishMode publishMode;
  final String statusText;
  final DateTime createdAt;
  final bool success;
  final List<BookSetCandidate> sets;
  final List<String> succeededSetIds;
  final bool isDraft;

  bool get canResume => sets.isNotEmpty;

  TaskRecord copyWith({
    String? title,
    int? photoCount,
    int? setCount,
    PublishMode? publishMode,
    String? statusText,
    bool? success,
    List<BookSetCandidate>? sets,
    List<String>? succeededSetIds,
    bool? isDraft,
  }) {
    return TaskRecord(
      id: id,
      title: title ?? this.title,
      photoCount: photoCount ?? this.photoCount,
      setCount: setCount ?? this.setCount,
      publishMode: publishMode ?? this.publishMode,
      statusText: statusText ?? this.statusText,
      createdAt: createdAt,
      success: success ?? this.success,
      sets: sets ?? this.sets,
      succeededSetIds: succeededSetIds ?? this.succeededSetIds,
      isDraft: isDraft ?? this.isDraft,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'photoCount': photoCount,
        'setCount': setCount,
        'publishMode': publishMode.apiValue,
        'statusText': statusText,
        'createdAt': createdAt.toIso8601String(),
        'success': success,
        'isDraft': isDraft,
        'succeededSetIds': succeededSetIds,
        'sets': sets.map((s) => s.toJson()).toList(),
      };

  factory TaskRecord.fromJson(Map<String, dynamic> json) => TaskRecord(
        id: json['id'] as String,
        title: json['title'] as String,
        photoCount: (json['photoCount'] as num).toInt(),
        setCount: (json['setCount'] as num).toInt(),
        publishMode: PublishMode.fromApi(json['publishMode'] as String?),
        statusText: json['statusText'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        success: json['success'] == true,
        sets: (json['sets'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => BookSetCandidate.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        succeededSetIds: (json['succeededSetIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        isDraft: json['isDraft'] == true,
      );
}

class ConnectionTestState {
  const ConnectionTestState({this.testing = false, this.ok, this.message = ''});
  static const idle = ConnectionTestState();
  final bool testing;
  final bool? ok;
  final String message;
}

class IsbnCandidate {
  const IsbnCandidate({
    required this.isbn,
    required this.title,
    required this.author,
    required this.publisher,
    required this.confidence,
  });

  final String isbn;
  final String title;
  final String author;
  final String publisher;
  final double confidence;

  factory IsbnCandidate.fromJson(Map<String, dynamic> json) => IsbnCandidate(
        isbn: json['isbn'] as String? ?? '',
        title: json['title'] as String? ?? '',
        author: json['author'] as String? ?? '',
        publisher: json['publisher'] as String? ?? '',
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
      );
}

class IsbnLookupResult {
  const IsbnLookupResult({required this.candidates, required this.cached, required this.query});
  final List<IsbnCandidate> candidates;
  final bool cached;
  final String query;
}

class ApiTask {
  const ApiTask({required this.id, required this.status, required this.publishMode});
  final String id;
  final String status;
  final PublishMode publishMode;

  factory ApiTask.fromJson(Map<String, dynamic> json) => ApiTask(
        id: json['id'] as String,
        status: json['status'] as String? ?? 'DRAFT',
        publishMode: PublishMode.fromApi(json['publishMode'] as String?),
      );
}

class ApiListing {
  const ApiListing({
    required this.id,
    required this.status,
    required this.publishMode,
    this.productId,
    this.productStatus,
    this.lastErrorCode,
    this.lastErrorMessage,
  });

  final String id;
  final String status;
  final PublishMode publishMode;
  final String? productId;
  final int? productStatus;
  final String? lastErrorCode;
  final String? lastErrorMessage;

  factory ApiListing.fromJson(Map<String, dynamic> json) => ApiListing(
        id: json['id'] as String,
        status: json['status'] as String? ?? 'CREATED',
        publishMode: PublishMode.fromApi(json['publishMode'] as String?),
        productId: json['productId'] as String?,
        productStatus: (json['productStatus'] as num?)?.toInt(),
        lastErrorCode: json['lastErrorCode'] as String?,
        lastErrorMessage: json['lastErrorMessage'] as String?,
      );
}
