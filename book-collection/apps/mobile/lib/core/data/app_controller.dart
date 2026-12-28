// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../domain/description_policy.dart';
import '../domain/grouping_policy.dart';
import '../domain/isbn.dart';
import '../domain/models.dart';
import '../imaging/image_processor.dart';
import '../imaging/vision_prep.dart';
import '../network/ai_connection.dart';
import '../network/ai_count.dart';
import '../network/ai_description.dart';
import '../network/ai_grouping.dart';
import '../network/ai_set_info.dart';
import '../network/api_exception.dart';
import '../network/image_host.dart';
import '../network/isbn_lookup.dart';
import '../network/vision_planner.dart';
import '../network/xianyu_client.dart';
import '../ocr/isbn_recognizer.dart';
import '../ocr/orientation_detector.dart';
import 'local_store.dart';
import 'photo_picker.dart';
import '../platform/keep_alive.dart';
import '../platform/image_saver.dart';

class AddPhotosResult {
  const AddPhotosResult({this.added = 0, this.error});
  final int added;
  final String? error;
  bool get ok => error == null;
}

class AppController extends ChangeNotifier {
  AppController({
    required IsbnRecognizer recognizer,
    required ImageProcessor processor,
    required LocalRepository localRepo,
    required PhotoPicker photoPicker,
    XianyuApi? xianyuApi,
    ImageHosting? imageHosting,
    IsbnLookup? isbnLookup,
    ImageOrientationDetector? orientationDetector,
    IsbnLookup? aiIsbnLookup,
    BookCountEstimator? aiCountEstimator,
    AiConnectionTester? aiConnectionTester,
    DescriptionOptimizer? aiDescriptionOptimizer,
    GroupingOptimizer? aiGroupingOptimizer,
    SetInfoEnricher? aiSetInfoEnricher,
    VisionPlanner? visionPlanner,
    ImageSaver? imageSaver,
    Directory? processedDir,
    this.pollInterval = const Duration(milliseconds: 800),
    this.maxPolls = 75,
  })  : _recognizer = recognizer,
        _processor = processor,
        _localRepo = localRepo,
        _photoPicker = photoPicker,
        _xianyuApi = xianyuApi,
        _imageHosting = imageHosting,
        _isbnLookup = isbnLookup ?? PublicIsbnLookup(),
        _aiIsbnLookup = aiIsbnLookup,
        _aiCountEstimator = aiCountEstimator,
        _aiConnectionTester = aiConnectionTester ?? OpenAiCompatibleAiConnectionTester(),
        _orientationDetector = orientationDetector,
        _aiDescriptionOptimizer = aiDescriptionOptimizer,
        _aiGroupingOptimizer = aiGroupingOptimizer,
        _aiSetInfoEnricher = aiSetInfoEnricher,
        _visionPlanner = visionPlanner,
        _imageSaver = imageSaver ?? MethodChannelImageSaver(),
        _processedDir = processedDir;

  final IsbnRecognizer _recognizer;
  final ImageProcessor _processor;
  final LocalRepository _localRepo;
  final PhotoPicker _photoPicker;
  final XianyuApi? _xianyuApi;
  final ImageHosting? _imageHosting;
  final IsbnLookup _isbnLookup;
  final IsbnLookup? _aiIsbnLookup;
  final BookCountEstimator? _aiCountEstimator;
  final AiConnectionTester _aiConnectionTester;
  final ImageOrientationDetector? _orientationDetector;
  final DescriptionOptimizer? _aiDescriptionOptimizer;
  final GroupingOptimizer? _aiGroupingOptimizer;
  final SetInfoEnricher? _aiSetInfoEnricher;
  final VisionPlanner? _visionPlanner;
  final ImageSaver _imageSaver;
  final Directory? _processedDir;
  final Duration pollInterval;
  final int maxPolls;

  SettingsModel settings = SettingsModel.defaults;
  List<TaskRecord> tasks = [];
  String? settingsError;
  ConnectionTestState xianyuTest = ConnectionTestState.idle;
  ConnectionTestState githubTest = ConnectionTestState.idle;
  ConnectionTestState aiTest = ConnectionTestState.idle;

  List<PhotoItem> availablePhotos = [];
  final Set<String> selectedIds = {};
  bool loadingPhotos = false;
  String? pickerError;
  bool addingPhotosToSet = false;

  bool isProcessing = false;
  bool isCancelling = false;
  bool _cancelRequested = false;
  double processProgress = 0;
  int processStep = 0;
  List<PhotoItem> previews = [];
  String? processError;
  List<BookSetCandidate> sets = [];
  final Set<String> selectedSetIds = {};
  bool isOptimizingDescriptions = false;
  int aiOptimizingIndex = 0;
  bool isGroupingWithAi = false;
  List<PhotoItem> _lastProcessedPhotos = [];
  bool savingTask = false;
  String? _activeTaskId;
  Set<String> _completedSetIds = {};
  Future<void> _saveChain = Future<void>.value();

  bool isPublishing = false;
  bool publishFinished = false;
  bool publishHadError = false;
  String? publishError;
  PublishMode? runMode;
  int runPhotoCount = 0;
  int runSetCount = 0;
  List<ListingProgress> publishRows = [];

  bool get isAutoPublishOn => settings.autoPublishToXianyu;
  int get selectedCount => selectedIds.length;
  double get estimatedSizeMb => selectedCount * 2.4;
  int get setPhotoCount => sets.fold<int>(0, (n, s) => n + s.photos.length);
  int get pendingPublishCount => sets.where((s) => !_completedSetIds.contains(s.id)).length;
  bool isSetSelected(String id) => selectedSetIds.contains(id);
  int get selectedSetCount => sets.where((s) => selectedSetIds.contains(s.id)).length;
  void toggleSetSelection(String id) {
    if (selectedSetIds.contains(id)) {
      selectedSetIds.remove(id);
    } else {
      selectedSetIds.add(id);
    }
    notifyListeners();
  }
  void selectAllSets() {
    selectedSetIds
      ..clear()
      ..addAll(sets.map((s) => s.id));
    notifyListeners();
  }
  void clearSetSelection() {
    selectedSetIds.clear();
    notifyListeners();
  }
  bool get hasCompletedSets => sets.isNotEmpty && pendingPublishCount < sets.length;
  TaskRecord? get activeTask {
    final id = _activeTaskId;
    if (id == null) return null;
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// 服务端已移除：启动只读本地数据，不等待任何网络请求。
  Future<void> initialize() async {
    try {
      _processedDir?.createSync(recursive: true);
      settings = await _localRepo.loadSettings();
      tasks = await _localRepo.loadTasks();
    } catch (_) {
      settings = SettingsModel.defaults;
      tasks = [];
    }
    notifyListeners();
  }

  Future<void> updateSettings(SettingsModel next) async {
    settings = next;
    settingsError = null;
    xianyuTest = ConnectionTestState.idle;
    githubTest = ConnectionTestState.idle;
    aiTest = ConnectionTestState.idle;
    await _localRepo.saveSettings(settings);
    notifyListeners();
  }

  String _errText(Object e) => e is ApiException ? e.message : '$e';

  Future<void> _saveSettingsRaw(SettingsModel next) async {
    settings = next;
    settingsError = null;
    await _localRepo.saveSettings(settings);
  }

  Future<String?> refreshXianyuShop() async {
    final err = await _refreshXianyuShopInternal();
    if (err != null) {
      xianyuTest = ConnectionTestState(ok: false, message: err);
    } else {
      final label = settings.xianyuShopName.trim().isNotEmpty
          ? settings.xianyuShopName.trim()
          : settings.xianyuShopUserName.trim();
      xianyuTest = ConnectionTestState(ok: true, message: '连接成功${label.isEmpty ? '' : '：$label'}');
    }
    notifyListeners();
    return err;
  }

  Future<String?> _refreshXianyuShopInternal() async {
    if (_xianyuApi == null && !settings.isXianyuConfigured) {
      return '请先填写闲管家 AppKey 和 AppSecret';
    }
    final xianyu = _xianyuApi ??
        XianyuDirectClient(
          config: XianyuConfig(
            appKey: settings.xianyuAppKey.trim(),
            appSecret: settings.xianyuAppSecret.trim(),
            shopUserName: settings.xianyuShopUserName.trim(),
          ),
        );
    try {
      final shops = await xianyu.listAuthorizedShops();
      if (shops.isEmpty) {
        return '未查询到已授权店铺，请确认闲管家应用已上线且店铺已授权';
      }
      final shop = shops.first;
      await _saveSettingsRaw(settings.copyWith(
        xianyuShopUserName: shop.userName,
        xianyuShopName: shop.shopName,
      ));
      notifyListeners();
      return null;
    } catch (e) {
      return _errText(e);
    }
  }

  Future<void> testXianyuConnection() async {
    if (xianyuTest.testing) return;
    xianyuTest = const ConnectionTestState(testing: true, message: '正在连接闲管家…');
    notifyListeners();
    final err = await _refreshXianyuShopInternal();
    if (err == null) {
      final label = settings.xianyuShopName.trim().isNotEmpty
          ? settings.xianyuShopName.trim()
          : settings.xianyuShopUserName.trim();
      xianyuTest = ConnectionTestState(ok: true, message: '连接成功${label.isEmpty ? '' : '：$label'}');
    } else {
      xianyuTest = ConnectionTestState(ok: false, message: err);
    }
    notifyListeners();
  }

  Future<void> testGithubConnection() async {
    if (githubTest.testing) return;
    if (_imageHosting == null && !settings.isImageHostConfigured) {
      githubTest = const ConnectionTestState(ok: false, message: '请先填写 GitHub Token 和仓库');
      notifyListeners();
      return;
    }
    githubTest = const ConnectionTestState(testing: true, message: '正在连接 GitHub…');
    notifyListeners();
    try {
      final host = _imageHosting;
      if (host is ImageHostConnectionTester) {
        await (host as ImageHostConnectionTester).testConnection();
      } else if (host != null) {
        throw ApiException('当前图床不支持连接测试', code: 'NOT_CONFIGURED');
      } else {
        final branch = settings.githubBranch.trim().isEmpty ? 'main' : settings.githubBranch.trim();
        await GitHubImageHost(
          token: settings.githubToken.trim(),
          repo: settings.githubRepo.trim(),
          branch: branch,
        ).testConnection();
      }
      final branch = settings.githubBranch.trim().isEmpty ? 'main' : settings.githubBranch.trim();
      githubTest = ConnectionTestState(
        ok: true,
        message: '连接成功：${settings.githubRepo.trim()}@$branch',
      );
    } catch (e) {
      githubTest = ConnectionTestState(ok: false, message: _errText(e));
    }
    notifyListeners();
  }

  Future<void> testAiConnection() async {
    if (aiTest.testing) return;
    aiTest = const ConnectionTestState(testing: true, message: '正在连接大模型…');
    notifyListeners();
    try {
      await _aiConnectionTester.testConnection(
        baseUrl: settings.aiBaseUrl.trim(),
        apiKey: settings.aiApiKey.trim(),
        model: settings.aiModel.trim(),
      );
      aiTest = ConnectionTestState(ok: true, message: '连接成功：${settings.aiModel.trim()}');
    } catch (e) {
      aiTest = ConnectionTestState(ok: false, message: _errText(e));
    }
    notifyListeners();
  }

  Future<void> setAutoPublish(bool value) async {
    settings = settings.copyWith(autoPublishToXianyu: value);
    settingsError = null;
    await _localRepo.saveSettings(settings);
    notifyListeners();
  }

  Future<void> openPicker() async {
    availablePhotos = [];
    selectedIds.clear();
    loadingPhotos = true;
    pickerError = null;
    notifyListeners();
    try {
      final photos = await _photoPicker.pickPhotos();
      availablePhotos = photos;
      // 系统相册已经多选过，回到 App 后默认全部选中；仍可点选移除/清空
      selectedIds.addAll(photos.map((p) => p.id));
    } catch (e) {
      pickerError = '无法读取相册：$e';
    }
    loadingPhotos = false;
    notifyListeners();
  }

  void togglePhoto(String id) {
    if (selectedIds.contains(id)) {
      selectedIds.remove(id);
    } else {
      selectedIds.add(id);
    }
    notifyListeners();
  }

  /// 手动标记 / 取消“套装起始图”。
  void toggleSetStart(String id) {
    final index = availablePhotos.indexWhere((p) => p.id == id);
    if (index < 0) return;
    final p = availablePhotos[index];
    availablePhotos[index] = p.copyWith(isSetStart: !p.isSetStart);
    notifyListeners();
  }

  void selectAllOrClear() {
    if (selectedIds.length == availablePhotos.length && availablePhotos.isNotEmpty) {
      selectedIds.clear();
    } else {
      selectedIds
        ..clear()
        ..addAll(availablePhotos.map((p) => p.id));
    }
    notifyListeners();
  }

  void removeSelected(String id) {
    selectedIds.remove(id);
    notifyListeners();
  }

  void clearSelection() {
    selectedIds.clear();
    notifyListeners();
  }

  void cancelProcessing() {
    if (!isProcessing) return;
    _cancelRequested = true;
    isCancelling = true;
    notifyListeners();
  }

  void _finishCancelled() {
    unawaited(KeepAlive.stop());
    isProcessing = false;
    isCancelling = false;
    _cancelRequested = false;
    processProgress = 0;
    processStep = 0;
    previews = [];
    sets = [];
    processError = null;
    notifyListeners();
  }

  VisionPlanner? _resolveVisionPlanner() {
    if (_visionPlanner != null) return _visionPlanner;
    if (!settings.isAiConfigured) return null;
    return OpenAiCompatibleVisionPlanner(
      baseUrl: settings.aiBaseUrl.trim(),
      apiKey: settings.aiApiKey.trim(),
      model: settings.aiModel.trim(),
    );
  }

  Future<ProcessedImage> _processPhoto(
    Uint8List bytes, {
    int? rotationDeg,
    NormalizedCrop? crop,
  }) {
    final processor = _processor;
    if (processor is PlannedImageProcessor) {
      return (processor as PlannedImageProcessor).processPlanned(bytes, forcedRotationDeg: rotationDeg, crop: crop);
    }
    return processor.process(bytes, forcedRotationDeg: rotationDeg);
  }

  Future<int?> _verifyRotation(VisionPlanner planner, Uint8List processedBytes) async {
    try {
      final correction = await planner.verifyUpright(processedBytes);
      final normalized = ((correction % 360) + 360) % 360;
      if (normalized != 0 && normalized != 90 && normalized != 180 && normalized != 270) return null;
      return normalized;
    } catch (_) {
      return null;
    }
  }

  List<PhotoGroup>? _groupsFromAiIndices(List<PhotoItem> photos, List<List<int>> rawGroups) {
    final seen = <int>{};
    final groups = <PhotoGroup>[];
    for (var gi = 0; gi < rawGroups.length; gi++) {
      final groupPhotos = <PhotoItem>[];
      for (final idx in rawGroups[gi]) {
        if (idx < 0 || idx >= photos.length || !seen.add(idx)) return null;
        groupPhotos.add(photos[idx]);
      }
      if (groupPhotos.isEmpty) return null;
      groups.add(PhotoGroup(key: 'ai:${gi + 1}', titleHint: '套装 ${gi + 1}', photos: groupPhotos));
    }
    if (seen.length != photos.length) return null;
    return groups;
  }

  Future<void> processSelected() async {
    if (selectedIds.isEmpty || isProcessing) return;
    final chosen = availablePhotos.where((p) => selectedIds.contains(p.id)).toList();
    final visionPlanner = _resolveVisionPlanner();
    final startingText = visionPlanner != null
        ? '正在整理图片 0/${chosen.length}（AI 识别旋转/裁剪）…'
        : '正在整理图片 0/${chosen.length}（旋转/裁剪/提亮）…';
    await KeepAlive.start(text: startingText);
    isProcessing = true;
    isCancelling = false;
    _cancelRequested = false;
    processProgress = 0;
    processStep = 0;
    previews = [];
    sets = [];
    processError = null;
    _activeTaskId = null;
    _completedSetIds = {};
    notifyListeners();

    unawaited(KeepAlive.update(startingText));
    var visionDisabled = visionPlanner == null;
    var visionConsecutiveFailures = 0;
    try {
      final processed = <PhotoItem>[];
      for (var i = 0; i < chosen.length; i++) {
        if (_cancelRequested) {
          _finishCancelled();
          return;
        }
        final photo = chosen[i];
        Uint8List? bytes = photo.bytes;
        if (bytes == null || bytes.isEmpty) {
          try {
            bytes = await File(photo.path).readAsBytes();
          } catch (_) {
            bytes = null;
          }
        }
        if (bytes == null || bytes.isEmpty) {
          processError = '照片「${photo.name}」读取失败';
          continue;
        }
        try {
          int? detectedRotation;
          NormalizedCrop? plannedCrop;
          var visionPlanned = false;
          if (visionPlanner != null && !visionDisabled) {
            unawaited(KeepAlive.update('正在 AI 识别第 ${i + 1}/${chosen.length} 张旋转/裁剪…'));
            try {
              final plan = await visionPlanner.planPhoto(bytes);
              if (_cancelRequested) {
                _finishCancelled();
                return;
              }
              detectedRotation = plan.rotationDeg;
              plannedCrop = plan.crop;
              visionPlanned = true;
              visionConsecutiveFailures = 0;
            } catch (_) {
              visionConsecutiveFailures += 1;
              if (visionConsecutiveFailures >= 2) {
                visionDisabled = true;
              }
            }
          }
          if (!visionPlanned && _orientationDetector != null) {
            try {
              detectedRotation = await _orientationDetector.detect(bytes);
            } catch (_) {}
          }
          if (_cancelRequested) {
            _finishCancelled();
            return;
          }
          var out = await _processPhoto(bytes, rotationDeg: detectedRotation, crop: plannedCrop);
          if (visionPlanned && visionPlanner != null) {
            for (var check = 0; check < 2; check++) {
              if (_cancelRequested) {
                _finishCancelled();
                return;
              }
              unawaited(KeepAlive.update('正在 AI 校验方向 ${i + 1}/${chosen.length}…'));
              final correction = await _verifyRotation(visionPlanner, out.bytes);
              if (correction == null || correction == 0) break;
              detectedRotation = ((detectedRotation ?? 0) + correction) % 360;
              out = await _processPhoto(bytes, rotationDeg: detectedRotation, crop: plannedCrop);
            }
          }
          if (_cancelRequested) {
            _finishCancelled();
            return;
          }
          PhotoItem pp;
          if (_processedDir != null) {
            final outFile = File('${_processedDir.path}/${photo.id}_${DateTime.now().microsecondsSinceEpoch}.jpg');
            await outFile.writeAsBytes(out.bytes, flush: false);
            pp = photo.copyWith(
              processedPath: outFile.path,
              width: out.width,
              height: out.height,
              rotationDeg: out.rotationDeg,
              isIsbnPage: PhotoGroupingPolicy.isIsbnPageName(photo.name),
              multiBookHint: out.multiBookHint,
              bookCountHint: out.bookCountHint,
            );
          } else {
            pp = photo.copyWith(
              processedBytes: out.bytes,
              width: out.width,
              height: out.height,
              rotationDeg: out.rotationDeg,
              isIsbnPage: PhotoGroupingPolicy.isIsbnPageName(photo.name),
              multiBookHint: out.multiBookHint,
              bookCountHint: out.bookCountHint,
            );
          }
          processed.add(pp);
          previews.add(pp);
        } catch (e) {
          processError = '第 ${i + 1} 张处理失败：$e';
        }
        processProgress = 0.60 * ((i + 1) / chosen.length);
        processStep = 0;
        unawaited(KeepAlive.update(visionPlanner != null && !visionDisabled
            ? '已处理图片 ${i + 1}/${chosen.length}（AI 旋转/裁剪）…'
            : '正在整理图片 ${i + 1}/${chosen.length}（旋转/裁剪/提亮）…'));
        notifyListeners();
      }
      if (_cancelRequested) {
        _finishCancelled();
        return;
      }
      if (processed.isEmpty) {
        processError ??= '没有可处理的照片';
        isProcessing = false;
        unawaited(KeepAlive.stop());
        notifyListeners();
        return;
      }

      // Step 4: 本地直接识别 ISBN（条码优先 + OCR 兜底）
      for (var i = 0; i < processed.length; i++) {
        if (_cancelRequested) {
          _finishCancelled();
          return;
        }
        final photo = processed[i];
        IsbnRecognitionResult res;
        try {
          res = await _recognizer.recognize(photo);
        } catch (_) {
          res = const IsbnRecognitionResult();
        }
        final validIsbn = res.isbn != null && isValidIsbn13(res.isbn!) ? normalizeIsbn(res.isbn!) : null;
        final isbnLike = res.isIsbnLike || isIsbnLikeText(res.ocrText);
        processed[i] = photo.copyWith(
          isbn: validIsbn,
          ocrText: res.ocrText,
          isIsbnPage: photo.isIsbnPage || isbnLike,
        );
        processProgress = 0.60 + 0.18 * ((i + 1) / processed.length);
        processStep = 1;
        unawaited(KeepAlive.update('正在识别 ISBN ${i + 1}/${processed.length}…'));
        notifyListeners();
      }
      if (_cancelRequested) {
        _finishCancelled();
        return;
      }

      // 第 3 步：按套装分组；配置大模型时优先用视觉模型看联系表分组，失败回退本地规则
      processStep = 2;
      processProgress = 0.78;
      notifyListeners();
      _lastProcessedPhotos = List<PhotoItem>.from(processed);
      List<PhotoGroup>? groups;
      if (visionPlanner != null && !visionDisabled) {
        unawaited(KeepAlive.update('正在 AI 识别套装分组…'));
        notifyListeners();
        try {
          final inputs = processed
              .map((p) => VisionImageInput(
                    bytes: p.processedBytes,
                    path: p.processedPath ?? p.path,
                  ))
              .toList();
          final rawGroups = await visionPlanner.groupPhotos(inputs);
          if (_cancelRequested) {
            _finishCancelled();
            return;
          }
          groups = _groupsFromAiIndices(processed, rawGroups);
        } catch (_) {
          groups = null;
        }
      }
      groups ??= PhotoGroupingPolicy.group(processed);
      unawaited(KeepAlive.update('正在按套装分组…'));
      sets = await _buildCandidatesFromGroups(groups);
      if (_cancelRequested) {
        _finishCancelled();
        return;
      }
      selectedSetIds
        ..clear()
        ..addAll(sets.map((s) => s.id));

      // 第 4 步：配置了大模型时自动生成套装描述；未配置直接跳过
      processStep = 3;
      await _runDescriptionStep();
      if (_cancelRequested) {
        _finishCancelled();
        return;
      }
      processProgress = 1;
      processStep = 3;
      try {
        await _saveTaskRecord(
          isDraft: true,
          statusText: '处理完成 · 可继续编辑发布',
          mode: PublishMode.xianyuPublishThenDown,
          success: false,
        );
      } catch (_) {}
      isProcessing = false;
      isCancelling = false;
      unawaited(KeepAlive.stop());
      notifyListeners();
    } catch (e) {
      processError = '处理失败：$e';
      isProcessing = false;
      isCancelling = false;
      unawaited(KeepAlive.stop());
      notifyListeners();
    }
  }

  /// 返回校验错误；null 表示保存成功。
  String? updateSet({
    required String setId,
    String? title,
    String? isbn,
    int? actualCount,
    String? description,
  }) {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index < 0) return '套装不存在';
    final current = sets[index];
    final newIsbn = isbn == null ? current.isbn : normalizeIsbn(isbn);
    final newCount = actualCount ?? current.actualCount;
    final newTitle = title?.trim().isNotEmpty == true ? title!.trim() : current.title;
    if (!isValidIsbn13(newIsbn)) return 'ISBN 不是有效的 13 位 ISBN';
    if (newCount < 1 || newCount > 200) return '册数必须在 1–200 之间';
    final newDescription = description ??
        (newCount != current.actualCount
            ? DescriptionPolicy.generateTemplate(
                title: newTitle,
                actualCount: newCount,
                author: current.author,
                publisher: current.publisher,
                ageRange: current.ageRange,
              )
            : current.description);
    final errors = DescriptionPolicy.validate(description: newDescription, actualCount: newCount);
    if (errors.isNotEmpty) return errors.first;
    sets[index] = current.copyWith(
      title: newTitle,
      isbn: newIsbn,
      actualCount: newCount,
      description: newDescription,
      isbnPending: false,
    );
    _completedSetIds.remove(setId);
    notifyListeners();
    unawaited(_autosaveEdited());
    return null;
  }

  Future<void> _autosaveEdited() async {
    if (sets.isEmpty) return;
    try {
      await _saveTaskRecord(
        isDraft: true,
        statusText: activeTask?.isDraft == true ? '处理完成 · 可继续编辑发布' : '已编辑 · 可继续发布',
        mode: PublishMode.xianyuPublishThenDown,
        success: false,
      );
    } catch (_) {}
  }

  /// 手动把某套并入上一套（自动分组多切时兜底）。
  String? mergeSetWithPrevious(String setId) {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index <= 0) return '没有可合并的上一套';
    final previous = sets[index - 1];
    final current = sets[index];
    final combinedPhotos = [...previous.photos, ...current.photos];
    final group = PhotoGroup(key: 'seq:merged', titleHint: previous.title, photos: combinedPhotos);
    final count = PhotoGroupingPolicy.actualCountOf(group);
    var isbn = previous.isbn;
    if (!isValidIsbn13(isbn) && isValidIsbn13(current.isbn)) isbn = current.isbn;
    final pending = !isValidIsbn13(isbn);
    final description = DescriptionPolicy.generateTemplate(
      title: previous.title,
      actualCount: count,
      author: previous.author,
      publisher: previous.publisher,
    );
    sets[index - 1] = previous.copyWith(
      isbn: isbn,
      actualCount: count,
      description: description,
      photos: combinedPhotos,
      isbnPending: pending,
    );
    final keepSelected = selectedSetIds.contains(previous.id) || selectedSetIds.contains(current.id);
    sets.removeAt(index);
    selectedSetIds.remove(current.id);
    if (keepSelected) selectedSetIds.add(previous.id);
    _completedSetIds.remove(previous.id);
    _completedSetIds.remove(current.id);
    notifyListeners();
    unawaited(_autosaveEdited());
    return null;
  }

  /// 从手机相册（本地图片库）选择图片，处理后追加到指定套装。
  Future<AddPhotosResult> addPhotosToSet(String setId) async {
    if (sets.indexWhere((s) => s.id == setId) < 0) {
      return const AddPhotosResult(error: '套装不存在');
    }
    if (addingPhotosToSet) return const AddPhotosResult();
    addingPhotosToSet = true;
    notifyListeners();
    try {
      final picked = await _photoPicker.pickPhotos();
      if (picked.isEmpty) return const AddPhotosResult();
      final visionPlanner = _resolveVisionPlanner();
      final added = <PhotoItem>[];
      for (final photo in picked) {
        try {
          final processed = await _processAddedPhoto(photo, visionPlanner);
          if (processed != null) added.add(processed);
        } catch (_) {
          continue;
        }
      }
      if (added.isEmpty) return const AddPhotosResult(error: '所选图片读取或处理失败');
      final index = sets.indexWhere((s) => s.id == setId);
      if (index < 0) return const AddPhotosResult(error: '套装不存在');
      final set = sets[index];
      sets[index] = set.copyWith(photos: [...set.photos, ...added]);
      previews = [...previews, ...added];
      _completedSetIds.remove(setId);
      notifyListeners();
      await _autosaveEdited();
      return AddPhotosResult(added: added.length);
    } catch (e) {
      return AddPhotosResult(error: '加入图片失败：$e');
    } finally {
      addingPhotosToSet = false;
      notifyListeners();
    }
  }

  Future<PhotoItem?> _processAddedPhoto(PhotoItem photo, VisionPlanner? visionPlanner) async {
    Uint8List? bytes = photo.bytes;
    if (bytes == null || bytes.isEmpty) {
      try {
        bytes = await File(photo.path).readAsBytes();
      } catch (_) {
        bytes = null;
      }
    }
    if (bytes == null || bytes.isEmpty) return null;
    int? detectedRotation;
    NormalizedCrop? plannedCrop;
    var visionPlanned = false;
    if (visionPlanner != null) {
      try {
        final plan = await visionPlanner.planPhoto(bytes);
        detectedRotation = plan.rotationDeg;
        plannedCrop = plan.crop;
        visionPlanned = true;
      } catch (_) {}
    }
    final orientationDetector = _orientationDetector;
    if (!visionPlanned && orientationDetector != null) {
      try {
        detectedRotation = await orientationDetector.detect(bytes);
      } catch (_) {}
    }
    var out = await _processPhoto(bytes, rotationDeg: detectedRotation, crop: plannedCrop);
    if (visionPlanned && visionPlanner != null) {
      for (var check = 0; check < 2; check++) {
        final correction = await _verifyRotation(visionPlanner, out.bytes);
        if (correction == null || correction == 0) break;
        detectedRotation = ((detectedRotation ?? 0) + correction) % 360;
        out = await _processPhoto(bytes, rotationDeg: detectedRotation, crop: plannedCrop);
      }
    }
    if (_processedDir != null) {
      await _processedDir.create(recursive: true);
      final outFile = File('${_processedDir.path}/${photo.id}_${DateTime.now().microsecondsSinceEpoch}.jpg');
      await outFile.writeAsBytes(out.bytes, flush: false);
      return photo.copyWith(
        processedPath: outFile.path,
        width: out.width,
        height: out.height,
        rotationDeg: out.rotationDeg,
        isIsbnPage: false,
        multiBookHint: out.multiBookHint,
        bookCountHint: out.bookCountHint,
      );
    }
    return photo.copyWith(
      processedBytes: out.bytes,
      width: out.width,
      height: out.height,
      rotationDeg: out.rotationDeg,
      isIsbnPage: false,
      multiBookHint: out.multiBookHint,
      bookCountHint: out.bookCountHint,
    );
  }

  /// 从套装中移除一张图片（至少保留一张）。
  String? removePhotoFromSet({required String setId, required String photoId}) {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index < 0) return '套装不存在';
    final set = sets[index];
    if (!set.photos.any((p) => p.id == photoId)) return '图片不存在';
    if (set.photos.length <= 1) return '套装至少保留一张图片';
    sets[index] = set.copyWith(photos: set.photos.where((p) => p.id != photoId).toList());
    previews = previews.where((p) => p.id != photoId).toList();
    _completedSetIds.remove(setId);
    notifyListeners();
    unawaited(_autosaveEdited());
    return null;
  }

  /// 把某套套装里的图片保存到本地相册。
  /// [original] 为 true 时直接保存手机相册里的原始照片字节（不旋转/裁剪/提亮、不重新压缩）；
  /// 默认保存处理后的图片，保持处理时的原始像素分辨率。
  Future<SaveImagesResult> saveSetImagesToLocal(String setId, {bool original = false}) async {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index < 0) return const SaveImagesResult(saved: 0, error: '套装不存在');
    final set = sets[index];
    final nonIsbn = set.photos
        .where((p) => !PhotoGroupingPolicy.isIsbnMarker(p) && !isIsbnLikeText(p.ocrText))
        .toList();
    final targets = nonIsbn.isEmpty ? set.photos : nonIsbn;
    if (targets.isEmpty) return const SaveImagesResult(saved: 0, error: '套装里没有可保存的图片');
    final baseName = _safeFilename(set.title.isEmpty ? '书集' : set.title);
    var saved = 0;
    var location = '';
    for (var i = 0; i < targets.length; i++) {
      final photo = targets[i];
      Uint8List? bytes;
      String filename;
      if (original) {
        bytes = photo.bytes;
        if (bytes == null || bytes.isEmpty) {
          if (photo.path.isNotEmpty) {
            try {
              bytes = await File(photo.path).readAsBytes();
            } catch (_) {
              bytes = null;
            }
          }
        }
        final ext = _imageExtension(photo.name.isNotEmpty ? photo.name : photo.path);
        filename = '${baseName}_原图_${i + 1}.$ext';
      } else {
        bytes = photo.processedBytes;
        if (bytes == null || bytes.isEmpty) {
          final path = photo.processedPath ?? photo.path;
          if (path.isNotEmpty) {
            try {
              bytes = await File(path).readAsBytes();
            } catch (_) {
              bytes = null;
            }
          }
        }
        if (bytes == null || bytes.isEmpty) bytes = photo.bytes;
        filename = '${baseName}_${i + 1}.jpg';
      }
      if (bytes == null || bytes.isEmpty) continue;
      try {
        location = await _imageSaver.saveImage(
          bytes: bytes,
          filename: filename,
        );
        saved += 1;
      } catch (e) {
        return SaveImagesResult(saved: saved, location: location, error: '保存失败：$e');
      }
    }
    if (saved == 0) return const SaveImagesResult(saved: 0, error: '没有可保存的图片');
    return SaveImagesResult(saved: saved, location: location);
  }

  String _imageExtension(String nameOrPath) {
    final dot = nameOrPath.lastIndexOf('.');
    if (dot < 0 || dot == nameOrPath.length - 1) return 'jpg';
    final ext = nameOrPath.substring(dot + 1).toLowerCase();
    if (ext == 'jpeg' || ext == 'jpg' || ext == 'png' || ext == 'webp') return ext;
    return 'jpg';
  }

  String _safeFilename(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return '书集';
    return cleaned.length > 40 ? cleaned.substring(0, 40).trim() : cleaned;
  }

  /// 手动修正单张处理图：追加旋转、裁剪、提亮。
  Future<String?> editPhoto({
    required String setId,
    required String photoId,
    int rotationDeltaDeg = 0,
    double cropLeft = 0,
    double cropTop = 0,
    double cropRight = 1,
    double cropBottom = 1,
    double gamma = 1.0,
  }) async {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index < 0) return '套装不存在';
    final set = sets[index];
    final photoIndex = set.photos.indexWhere((p) => p.id == photoId);
    if (photoIndex < 0) return '图片不存在';
    if (_processor is! ManualImageEditor) return '当前环境不支持手动编辑';
    final editor = _processor as ManualImageEditor;
    final photo = set.photos[photoIndex];
    try {
      Uint8List? bytes = photo.processedBytes;
      if (bytes == null || bytes.isEmpty) {
        final path = photo.processedPath ?? photo.path;
        if (path.isEmpty) return '找不到可编辑的图片';
        bytes = await File(path).readAsBytes();
      }
      final out = await editor.editImage(
        bytes: bytes,
        rotationDeltaDeg: rotationDeltaDeg,
        cropLeft: cropLeft,
        cropTop: cropTop,
        cropRight: cropRight,
        cropBottom: cropBottom,
        gamma: gamma,
      );
      final totalRotation = ((photo.rotationDeg + rotationDeltaDeg) % 360 + 360) % 360;
      PhotoItem updated;
      if (_processedDir != null) {
        await _processedDir.create(recursive: true);
        final outFile = File('${_processedDir.path}/${photo.id}_edit_${DateTime.now().microsecondsSinceEpoch}.jpg');
        await outFile.writeAsBytes(out.bytes, flush: false);
        updated = _photoWithProcessed(photo, processedPath: outFile.path, width: out.width, height: out.height, rotationDeg: totalRotation);
      } else {
        updated = _photoWithProcessed(photo, processedBytes: out.bytes, width: out.width, height: out.height, rotationDeg: totalRotation);
      }
      final photos = [...set.photos];
      photos[photoIndex] = updated;
      sets[index] = set.copyWith(photos: photos);
      previews = previews.map((p) => p.id == photo.id ? updated : p).toList();
      _completedSetIds.remove(setId);
      notifyListeners();
      await _autosaveEdited();
      return null;
    } catch (e) {
      return '编辑失败：$e';
    }
  }

  PhotoItem _photoWithProcessed(
    PhotoItem photo, {
    Uint8List? processedBytes,
    String? processedPath,
    required int width,
    required int height,
    required int rotationDeg,
  }) {
    return PhotoItem(
      id: photo.id,
      name: photo.name,
      path: photo.path,
      bytes: photo.bytes,
      processedBytes: processedBytes,
      processedPath: processedPath,
      width: width,
      height: height,
      rotationDeg: rotationDeg,
      isbn: photo.isbn,
      ocrText: photo.ocrText,
      isIsbnPage: photo.isIsbnPage,
      multiBookHint: photo.multiBookHint,
      bookCountHint: photo.bookCountHint,
      isSetStart: photo.isSetStart,
    );
  }

  Future<List<BookSetCandidate>> _buildCandidatesFromGroups(List<PhotoGroup> groups) async {
    final candidates = <BookSetCandidate>[];
    for (var i = 0; i < groups.length; i++) {
      if (_cancelRequested) break;
      final group = groups[i];
      final photoOcr = group.photos.map((p) => (p.ocrText ?? '')).toList();
      // 优先使用整体照画面识别出的书本数量（不依赖 OCR/大模型猜测）
      int? visualCount;
      if (group.photos.isNotEmpty && group.photos.first.bookCountHint != null && group.photos.first.bookCountHint! > 0) {
        visualCount = group.photos.first.bookCountHint;
      }
      if (visualCount == null) {
        for (final p in group.photos) {
          if (p.bookCountHint != null && p.bookCountHint! > 1) {
            visualCount = p.bookCountHint;
            break;
          }
        }
      }
      final ocrCount = PhotoGroupingPolicy.extractCountFromTexts(photoOcr);
      int? aiCount;
      if (visualCount == null && ocrCount == null) {
        final useAiCount = settings.isAiConfigured || _aiCountEstimator != null;
        if (useAiCount) {
          if (isProcessing) {
            unawaited(KeepAlive.update('正在识别套装册数 ${i + 1}/${groups.length}…'));
          }
          try {
            final estimator = _aiCountEstimator ??
                OpenAiCompatibleBookCountEstimator(
                  baseUrl: settings.aiBaseUrl.trim(),
                  apiKey: settings.aiApiKey.trim(),
                  model: settings.aiModel.trim(),
                );
            final countInputs = <String>[];
            for (var pi = 0; pi < photoOcr.length; pi++) {
              final mark = group.photos[pi].multiBookHint
                  ? '【整体照/多本书合影】'
                  : (pi == 0 ? '【第一张，可能是整体照】' : '');
              countInputs.add('$mark${photoOcr[pi]}');
            }
            aiCount = await estimator.estimate(
              photoOcrTexts: countInputs,
              fallbackPhotoCount: PhotoGroupingPolicy.actualCountOf(group),
            );
          } catch (_) {
            // 大模型册数识别失败时回退按图数量，不阻断
          }
        }
      }
      final count = visualCount ?? ocrCount ?? aiCount ?? PhotoGroupingPolicy.actualCountOf(group);

      String? isbn;
      String? source;
      String author = '';
      String publisher = '';
      var title = group.titleHint;
      final titleCandidates = PhotoGroupingPolicy.titleCandidates(photoOcr);
      final hintMeaningful = title.trim().isNotEmpty &&
          !title.startsWith('套装') &&
          !title.startsWith('待确认');
      if (!hintMeaningful && titleCandidates.isNotEmpty) {
        title = titleCandidates.first;
      }
      final queryTitle = hintMeaningful
          ? title.trim()
          : (titleCandidates.isNotEmpty ? titleCandidates.first : null);

      void applyCandidate(IsbnCandidate top, String src) {
        if (!isValidIsbn13(top.isbn)) return;
        isbn = normalizeIsbn(top.isbn);
        source = src;
        if (top.author.trim().isNotEmpty && author.isEmpty) author = top.author.trim();
        if (top.publisher.trim().isNotEmpty && publisher.isEmpty) publisher = top.publisher.trim();
        final topTitle = DescriptionPolicy.cleanTitle(top.title.trim());
        if (topTitle.isNotEmpty) {
          final placeholder = title.startsWith('待确认') || title.startsWith('套装');
          if (placeholder || topTitle.length > title.length || topTitle.contains(title)) {
            title = topTitle;
          }
        }
      }

      for (final photo in group.photos) {
        if (photo.isbn != null && isValidIsbn13(photo.isbn!)) {
          isbn = normalizeIsbn(photo.isbn!);
          source = 'LOCAL';
          break;
        }
      }
      if (isbn == null) {
        final ocrHints = group.photos
            .map((p) => (p.ocrText ?? '').trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final ocrText = ocrHints.join('\n');
        final canLookup = ocrHints.isNotEmpty || (queryTitle != null && queryTitle.isNotEmpty);
        final aiAvailable = _aiIsbnLookup != null || settings.isAiConfigured;
        if (isProcessing && canLookup) {
          unawaited(KeepAlive.update('正在联网查找 ISBN ${i + 1}/${groups.length}…'));
        }
        // 1) 配置了大模型时优先让大模型查 ISBN
        if (aiAvailable && canLookup) {
          final aiLookup = _aiIsbnLookup ??
              OpenAiCompatibleIsbnLookup(
                baseUrl: settings.aiBaseUrl.trim(),
                apiKey: settings.aiApiKey.trim(),
                model: settings.aiModel.trim(),
              );
          try {
            final found = await aiLookup.lookup(
              ocrText: ocrText,
              title: queryTitle ?? group.titleHint,
            );
            if (found.isNotEmpty) applyCandidate(found.first, 'AI_LOOKUP');
          } catch (_) {
            // 大模型不可用不阻断，继续走公开查找或待确认
          }
        }
        // 2) 公开数据源：豆瓣书目 -> 360 搜索 -> Google Books/Open Library
        if (isbn == null && canLookup) {
          try {
            final candidatesFound = await _isbnLookup.lookup(
              ocrText: ocrText,
              title: queryTitle ?? group.titleHint,
            );
            if (candidatesFound.isNotEmpty) {
              applyCandidate(candidatesFound.first, 'EXTERNAL_LOOKUP');
            }
          } catch (_) {
            // 外部查找失败不阻断，进入待确认
          }
        }
      }
      final finalIsbn = isbn;
      final pending = finalIsbn == null || finalIsbn.isEmpty || !isValidIsbn13(finalIsbn);
      final visiblePhotos = group.photos
          .where((p) => !PhotoGroupingPolicy.isIsbnMarker(p) && !isIsbnLikeText(p.ocrText))
          .toList();
      final setPhotos = visiblePhotos.isEmpty ? List<PhotoItem>.from(group.photos) : visiblePhotos;
      final description = DescriptionPolicy.generateTemplate(
        title: title,
        actualCount: count,
        author: author,
        publisher: publisher,
      );
      candidates.add(BookSetCandidate(
        id: 'set-${i + 1}',
        title: title,
        isbn: isbn ?? '',
        actualCount: count,
        author: author,
        publisher: publisher,
        description: description,
        photos: setPhotos,
        isbnPending: pending,
        isbnSource: source,
      ));
      if (isProcessing && groups.isNotEmpty) {
        processProgress = 0.78 + 0.08 * ((i + 1) / groups.length);
        notifyListeners();
      }
    }
    return candidates;
  }

  Future<void> _runDescriptionStep() async {
    final useVisionInfo = _aiSetInfoEnricher != null || settings.isAiConfigured;
    final useLegacyAi = !useVisionInfo && _aiDescriptionOptimizer != null;
    if (!useVisionInfo && !useLegacyAi) {
      processProgress = 1;
      return;
    }
    for (var i = 0; i < sets.length; i++) {
      if (_cancelRequested) return;
      processStep = 3;
      processProgress = 0.86 + 0.14 * (i / sets.length);
      unawaited(KeepAlive.update(useVisionInfo
          ? '正在 AI 识别套装信息与生成描述 ${i + 1}/${sets.length}…'
          : '正在生成套装描述 ${i + 1}/${sets.length}…'));
      notifyListeners();
      final set = sets[i];
      final ocrText = set.photos
          .map((p) => (p.ocrText ?? '').trim())
          .where((s) => s.isNotEmpty)
          .join(' ');
      try {
        if (useVisionInfo) {
          final enricher = _aiSetInfoEnricher ??
              OpenAiCompatibleSetInfoEnricher(
                baseUrl: settings.aiBaseUrl.trim(),
                apiKey: settings.aiApiKey.trim(),
                model: settings.aiModel.trim(),
              );
          final inputs = set.photos
              .map((p) => VisionImageInput(
                    bytes: p.processedBytes,
                    path: p.processedPath ?? p.path,
                  ))
              .toList();
          final info = await enricher.enrich(set: set, ocrText: ocrText, photos: inputs);
          if (_cancelRequested) return;
          final idx = sets.indexWhere((s) => s.id == set.id);
          if (idx >= 0) {
            sets[idx] = _applySetInfo(sets[idx], info);
          }
        } else {
          final optimizer = _aiDescriptionOptimizer!;
          final result = await optimizer.optimize(set: set, ocrText: ocrText);
          final errors = DescriptionPolicy.validate(description: result, actualCount: set.actualCount);
          if (errors.isEmpty) {
            final idx = sets.indexWhere((s) => s.id == set.id);
            if (idx >= 0) {
              sets[idx] = sets[idx].copyWith(description: result);
            }
          }
        }
      } catch (_) {
        // 自动生成失败保留默认模板，不阻断流程
      }
      processProgress = 0.86 + 0.14 * ((i + 1) / sets.length);
      notifyListeners();
    }
    processProgress = 1;
  }

  BookSetCandidate _applySetInfo(BookSetCandidate set, SetInfoResult info) {
    final newTitle = (info.title != null && info.title!.trim().isNotEmpty) ? info.title!.trim() : set.title;
    final newAuthor = (info.author != null && info.author!.trim().isNotEmpty) ? info.author!.trim() : set.author;
    final newPublisher = (info.publisher != null && info.publisher!.trim().isNotEmpty) ? info.publisher!.trim() : set.publisher;
    final newAgeRange = (info.ageRange != null && info.ageRange!.trim().isNotEmpty) ? info.ageRange!.trim() : set.ageRange;
    var newCount = set.actualCount;
    if (info.bookCount != null && info.bookCount! >= 1 && info.bookCount! <= 200) {
      newCount = info.bookCount!;
    }
    var newIsbn = set.isbn;
    var newSource = set.isbnSource;
    var newPending = set.isbnPending;
    final aiIsbn = info.isbn;
    if (aiIsbn != null && isValidIsbn13(aiIsbn)) {
      final currentValid = isValidIsbn13(set.isbn);
      if (!currentValid || set.isbnSource != 'LOCAL') {
        newIsbn = aiIsbn;
        newSource = 'AI_VISION';
        newPending = false;
      }
    }
    var description = info.description.trim().replaceAll(RegExp(r'系列(?:系列)+'), '系列');
    description = DescriptionPolicy.stripLeadingTitleLine(newTitle, description);
    if (description.isEmpty ||
        DescriptionPolicy.validate(description: description, actualCount: newCount).isNotEmpty) {
      description = DescriptionPolicy.generateTemplate(
        title: newTitle,
        actualCount: newCount,
        author: newAuthor,
        publisher: newPublisher,
        ageRange: newAgeRange,
      );
    }
    return set.copyWith(
      title: newTitle,
      actualCount: newCount,
      author: newAuthor,
      publisher: newPublisher,
      isbn: newIsbn,
      isbnSource: newSource,
      isbnPending: newPending,
      ageRange: newAgeRange,
      description: description,
    );
  }

  /// 手动保存当前套装为可继续操作的任务（不需要先配置发布）。
  Future<String?> saveCurrentTask() async {
    if (sets.isEmpty) return '当前没有可保存的套装';
    if (savingTask) return null;
    savingTask = true;
    notifyListeners();
    try {
      await _saveTaskRecord(
        isDraft: true,
        statusText: '已保存 · 可继续编辑发布',
        mode: PublishMode.xianyuPublishThenDown,
        success: false,
      );
      return null;
    } catch (e) {
      return '保存任务失败：$e';
    } finally {
      savingTask = false;
      notifyListeners();
    }
  }

  BookSetCandidate _cloneSet(BookSetCandidate s) =>
      BookSetCandidate.fromJson(Map<String, dynamic>.from(s.toJson()));

  Future<void> _saveTaskRecord({
    required bool isDraft,
    required String statusText,
    PublishMode? mode,
    bool? success,
  }) {
    final snapshot = sets.map(_cloneSet).toList();
    final completed = _completedSetIds.toList();
    final pendingFuture = _saveChain.then((_) => _writeTaskRecord(
          snapshot: snapshot,
          completed: completed,
          isDraft: isDraft,
          statusText: statusText,
          mode: mode,
          success: success,
        ));
    _saveChain = pendingFuture.catchError((_) {});
    return pendingFuture;
  }

  Future<void> _writeTaskRecord({
    required List<BookSetCandidate> snapshot,
    required List<String> completed,
    required bool isDraft,
    required String statusText,
    PublishMode? mode,
    bool? success,
  }) async {
    if (snapshot.isEmpty) return;
    final id = _activeTaskId ?? 'local-${DateTime.now().millisecondsSinceEpoch}';
    _activeTaskId = id;
    final existingIndex = tasks.indexWhere((t) => t.id == id);
    final existing = existingIndex >= 0 ? tasks[existingIndex] : null;
    final photoCount = snapshot.fold<int>(0, (n, s) => n + s.photos.length);
    final record = TaskRecord(
      id: id,
      title: '${snapshot.length} 个套装 · $photoCount 张照片',
      photoCount: photoCount,
      setCount: snapshot.length,
      publishMode: mode ?? existing?.publishMode ?? PublishMode.xianyuPublishThenDown,
      statusText: statusText,
      createdAt: existing?.createdAt ?? DateTime.now(),
      success: success ?? existing?.success ?? false,
      sets: snapshot,
      succeededSetIds: completed,
      isDraft: isDraft,
    );
    final next = List<TaskRecord>.from(tasks);
    if (existingIndex >= 0) {
      next[existingIndex] = record;
    } else {
      next.insert(0, record);
    }
    await _localRepo.saveTasks(next);
    tasks = next;
    notifyListeners();
  }

  /// 从任务记录恢复编辑现场，不重新处理图片。
  void restoreTask(TaskRecord task) {
    if (task.sets.isEmpty) return;
    sets = task.sets.map(_cloneSet).map((s) {
      final filtered = s.photos.where((p) => !PhotoGroupingPolicy.isIsbnMarker(p) && !isIsbnLikeText(p.ocrText)).toList();
      final photos = (filtered.isEmpty || filtered.length == s.photos.length) ? s.photos : filtered;
      var description = DescriptionPolicy.stripLeadingTitleLine(s.title, s.description);
      if (DescriptionPolicy.validate(description: description, actualCount: s.actualCount).isNotEmpty) {
        description = DescriptionPolicy.generateTemplate(
          title: s.title,
          actualCount: s.actualCount,
          author: s.author,
          publisher: s.publisher,
        );
      }
      return s.copyWith(photos: photos, description: description);
    }).toList();
    _activeTaskId = task.id;
    _completedSetIds = task.succeededSetIds.toSet();
    runPhotoCount = setPhotoCount;
    runSetCount = sets.length;
    runMode = task.publishMode;
    publishFinished = false;
    publishHadError = false;
    publishError = null;
    publishRows = [];
    processProgress = 1;
    processStep = 3;
    processError = null;
    previews = sets.expand((s) => s.photos).toList();
    availablePhotos = [];
    selectedIds.clear();
    selectedSetIds
      ..clear()
      ..addAll(sets.where((s) => !_completedSetIds.contains(s.id)).map((s) => s.id));
    if (selectedSetIds.isEmpty) {
      selectedSetIds.addAll(sets.map((s) => s.id));
    }
    notifyListeners();
  }

  Future<String?> groupWithAi() async {
    if (isGroupingWithAi) return null;
    if (_lastProcessedPhotos.isEmpty) return '没有可重新分组的照片';
    GroupingOptimizer optimizer;
    if (_aiGroupingOptimizer != null) {
      optimizer = _aiGroupingOptimizer;
    } else {
      if (!settings.isAiConfigured) {
        return '请先在「设置 → AI 描述优化」填写接口地址、模型和 API Key';
      }
      optimizer = OpenAiCompatibleGroupingOptimizer(
        baseUrl: settings.aiBaseUrl.trim(),
        apiKey: settings.aiApiKey.trim(),
        model: settings.aiModel.trim(),
      );
    }
    isGroupingWithAi = true;
    notifyListeners();
    try {
      final infos = <GroupingPhotoInfo>[];
      for (var i = 0; i < _lastProcessedPhotos.length; i++) {
        final p = _lastProcessedPhotos[i];
        infos.add(GroupingPhotoInfo(
          index: i,
          name: p.name,
          isbn: p.isbn ?? '',
          multiBookHint: p.multiBookHint,
          ocrText: p.ocrText ?? '',
        ));
      }
      final indexSets = await optimizer.group(infos);
      final groups = <PhotoGroup>[];
      for (var i = 0; i < indexSets.length; i++) {
        final photos = indexSets[i]
            .where((idx) => idx >= 0 && idx < _lastProcessedPhotos.length)
            .map((idx) => _lastProcessedPhotos[idx])
            .toList();
        if (photos.isNotEmpty) {
          groups.add(PhotoGroup(key: 'ai:${i + 1}', titleHint: '套装 ${i + 1}', photos: photos));
        }
      }
      if (groups.isNotEmpty) {
        sets = await _buildCandidatesFromGroups(groups);
        selectedSetIds
          ..clear()
          ..addAll(sets.map((s) => s.id));
      }
      isGroupingWithAi = false;
      notifyListeners();
      return null;
    } catch (e) {
      isGroupingWithAi = false;
      notifyListeners();
      return '$e';
    }
  }

  Future<String?> rotateSet(String setId, int deltaDegrees) async {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index < 0) return '套装不存在';
    final set = sets[index];
    final updatedPhotos = <PhotoItem>[];
    try {
      for (final photo in set.photos) {
        Uint8List? bytes = photo.bytes;
        if (bytes == null || bytes.isEmpty) {
          bytes = await File(photo.path).readAsBytes();
        }
        final rotation = ((photo.rotationDeg + deltaDegrees) % 360 + 360) % 360;
        final out = await _processor.process(bytes, forcedRotationDeg: rotation);
        if (_processedDir != null) {
          final outFile = File('${_processedDir.path}/${photo.id}_r$rotation.jpg');
          await outFile.writeAsBytes(out.bytes, flush: false);
          updatedPhotos.add(photo.copyWith(
            processedPath: outFile.path,
            width: out.width,
            height: out.height,
            rotationDeg: out.rotationDeg,
          ));
        } else {
          updatedPhotos.add(photo.copyWith(
            processedBytes: out.bytes,
            width: out.width,
            height: out.height,
            rotationDeg: out.rotationDeg,
          ));
        }
      }
      sets[index] = set.copyWith(photos: updatedPhotos);
      final byId = {for (final p in updatedPhotos) p.id: p};
      previews = previews.map((p) => byId[p.id] ?? p).toList();
      notifyListeners();
      return null;
    } catch (e) {
      return '旋转失败：$e';
    }
  }

  Future<String?> optimizeSetDescription(String setId) async {
    final index = sets.indexWhere((s) => s.id == setId);
    if (index < 0) return '套装不存在';
    return _optimizeSetAt(index);
  }

  Future<String?> _optimizeSetAt(int index) async {
    final set = sets[index];
    DescriptionOptimizer optimizer;
    if (_aiDescriptionOptimizer != null) {
      optimizer = _aiDescriptionOptimizer;
    } else {
      if (!settings.isAiConfigured) {
        return '请先在「设置 → AI 描述优化」填写接口地址、模型和 API Key';
      }
      optimizer = OpenAiCompatibleDescriptionOptimizer(
        baseUrl: settings.aiBaseUrl.trim(),
        apiKey: settings.aiApiKey.trim(),
        model: settings.aiModel.trim(),
      );
    }
    final ocrText = set.photos
        .map((p) => (p.ocrText ?? '').trim())
        .where((s) => s.isNotEmpty)
        .join(' ');
    try {
      final result = await optimizer.optimize(set: set, ocrText: ocrText);
      final errors = DescriptionPolicy.validate(description: result, actualCount: set.actualCount);
      if (errors.isNotEmpty) return errors.first;
      final idx = sets.indexWhere((s) => s.id == set.id);
      if (idx >= 0) {
        sets[idx] = sets[idx].copyWith(description: result);
        notifyListeners();
      }
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> optimizeAllDescriptions() async {
    if (isOptimizingDescriptions || sets.isEmpty) return null;
    isOptimizingDescriptions = true;
    aiOptimizingIndex = 0;
    notifyListeners();
    String? lastError;
    for (var i = 0; i < sets.length; i++) {
      aiOptimizingIndex = i + 1;
      notifyListeners();
      final err = await _optimizeSetAt(i);
      if (err != null) lastError = err;
    }
    isOptimizingDescriptions = false;
    aiOptimizingIndex = 0;
    notifyListeners();
    return lastError;
  }

  void _updateRow(
    int index, {
    required ListingStage stage,
    required String pillLabel,
    required String meta,
    String? error,
  }) {
    final row = publishRows[index];
    row.stage = stage;
    row.pillLabel = pillLabel;
    row.meta = meta;
    row.error = error;
    notifyListeners();
  }

  Future<XianyuProductDetail?> _pollDetail(XianyuApi xianyu, String productId, int target) async {
    final attempts = maxPolls < 1 ? 1 : maxPolls;
    for (var i = 0; i < attempts; i++) {
      try {
        final detail = await xianyu.getProductDetail(productId);
        if (detail.productStatus == target) return detail;
      } catch (_) {
        // 发布后状态同步是异步的，短暂网络/接口抖动时继续轮询，避免把已上架商品误判失败
      }
      if (i < attempts - 1) {
        await Future<void>.delayed(pollInterval);
      }
    }
    return null;
  }

  Future<void> deleteTask(String id) async {
    tasks = tasks.where((t) => t.id != id).toList();
    if (_activeTaskId == id) _activeTaskId = null;
    await _localRepo.saveTasks(tasks);
    notifyListeners();
  }

  Future<void> _cleanupUploadedImages(ImageHosting host, List<String> urls) async {
    for (var i = 0; i < urls.length; i += 4) {
      final chunk = urls.skip(i).take(4);
      await Future.wait(chunk.map((url) async {
        try {
          await host.deleteByUrl(url);
        } catch (_) {
          // 清理失败不影响发品结果
        }
      }));
    }
  }

  Future<void> startPublish() async {
    if (sets.isEmpty || isPublishing) return;
    final targets = sets.where((s) => selectedSetIds.isEmpty || selectedSetIds.contains(s.id)).toList();
    if (targets.isEmpty) return;
    await KeepAlive.start(text: '正在上传图片并同步闲管家…');
    isPublishing = true;
    publishFinished = false;
    publishHadError = false;
    publishError = null;
    runMode = PublishMode.xianyuPublishThenDown;
    runPhotoCount = targets.fold<int>(0, (n, s) => n + s.photos.length);
    runSetCount = targets.length;
    if (targets.every((s) => _completedSetIds.contains(s.id))) {
      for (final s in targets) {
        _completedSetIds.remove(s.id);
      }
    }
    publishRows = targets.map((s) => ListingProgress(setId: s.id, title: s.title)).toList();
    notifyListeners();

    final mode = runMode!;

    try {
      if (_xianyuApi == null && !settings.isXianyuConfigured) {
        throw ApiException('请先在「设置 → 闲管家」填写 AppKey 和 AppSecret', code: 'NOT_CONFIGURED');
      }
      if (_xianyuApi == null && settings.xianyuShopUserName.trim().isEmpty) {
        final shopErr = await refreshXianyuShop();
        if (shopErr != null) throw ApiException(shopErr, code: 'NOT_CONFIGURED');
      }
      if (_imageHosting == null && !settings.isImageHostConfigured) {
        throw ApiException('请先在「设置 → 图片图床」填写 GitHub Token 和仓库', code: 'NOT_CONFIGURED');
      }
      final xianyu = _xianyuApi ??
          XianyuDirectClient(
            config: XianyuConfig(
              appKey: settings.xianyuAppKey.trim(),
              appSecret: settings.xianyuAppSecret.trim(),
              shopUserName: settings.xianyuShopUserName.trim(),
            ),
          );
      final host = _imageHosting ??
          GitHubImageHost(
            token: settings.githubToken.trim(),
            repo: settings.githubRepo.trim(),
            branch: settings.githubBranch.trim().isEmpty ? 'main' : settings.githubBranch.trim(),
          );
      final shopUserName = settings.xianyuShopUserName.trim().isEmpty ? 'demo_shop' : settings.xianyuShopUserName.trim();

      for (var i = 0; i < targets.length; i++) {
        final set = targets[i];
        unawaited(KeepAlive.update('正在处理套装 ${i + 1}/${targets.length}：${set.title}'));
        if (_completedSetIds.contains(set.id)) {
          _updateRow(
            i,
            stage: ListingStage.onSale,
            pillLabel: '已上架',
            meta: '上次已完成，已跳过',
          );
          continue;
        }
        if (set.isbnPending || !isValidIsbn13(set.isbn)) {
          publishHadError = true;
          _updateRow(i, stage: ListingStage.failed, pillLabel: '失败', meta: 'ISBN 未确认，请先修改', error: 'ISBN 未确认');
          continue;
        }
        final descErrors = DescriptionPolicy.validate(description: set.description, actualCount: set.actualCount);
        if (descErrors.isNotEmpty) {
          publishHadError = true;
          _updateRow(i, stage: ListingStage.failed, pillLabel: '失败', meta: descErrors.first, error: descErrors.first);
          continue;
        }

        _updateRow(
          i,
          stage: ListingStage.saving,
          pillLabel: '准备中',
          meta: '正在上传图片并创建商品…',
        );

        final urls = <String>[];
        var productCreated = false;
        try {
          final productPhotos = set.photos.where((p) => !PhotoGroupingPolicy.isIsbnMarker(p) && !isIsbnLikeText(p.ocrText)).toList();
          final uploadPhotos = (productPhotos.isEmpty ? set.photos : productPhotos).take(9).toList();
          for (var j = 0; j < uploadPhotos.length; j++) {
            final photo = uploadPhotos[j];
            Uint8List? bytes = photo.processedBytes;
            if (bytes == null && photo.processedPath != null) {
              try {
                bytes = await File(photo.processedPath!).readAsBytes();
              } catch (_) {
                bytes = null;
              }
            }
            bytes ??= photo.bytes;
            if (bytes == null || bytes.isEmpty) continue;
            _updateRow(
              i,
              stage: ListingStage.saving,
              pillLabel: '准备中',
              meta: '上传图片 ${j + 1}/${uploadPhotos.length}…',
            );
            final url = await host.upload(bytes: bytes, filename: photo.name);
            urls.add(url);
            _updateRow(
              i,
              stage: ListingStage.saving,
              pillLabel: '准备中',
              meta: '确认图片公网可用 ${j + 1}/${uploadPhotos.length}…',
            );
            final resolvedUrl = await host.waitUntilAvailable(url);
            if (resolvedUrl.trim().isNotEmpty) {
              urls[urls.length - 1] = resolvedUrl.trim();
            }
          }
          if (urls.isEmpty) {
            throw StateError('没有可上传的商品图');
          }

          final payload = buildXianyuCreatePayload(set: set, imageUrls: urls, shopUserName: shopUserName);
          final productId = await xianyu.createProduct(payload);
          productCreated = true;

          _updateRow(
            i,
            stage: ListingStage.publishing,
            pillLabel: '上架中',
            meta: '闲管家创建并上架…',
          );
          await xianyu.publishProduct(productId, [shopUserName]);
          final detail22 = await _pollDetail(xianyu, productId, 22);
          if (detail22 == null) {
            publishHadError = true;
            publishError = '等待商品状态 22（销售中）超时';
            _updateRow(
              i,
              stage: ListingStage.failed,
              pillLabel: '失败',
              meta: '上架超时，可重试',
              error: publishError,
            );
            continue;
          }
          _completedSetIds.add(set.id);
          _updateRow(
            i,
            stage: ListingStage.onSale,
            pillLabel: '已上架',
            meta: 'product_status 22 · 销售中',
          );
          await _cleanupUploadedImages(host, urls);
        } catch (e) {
          publishHadError = true;
          publishError = '$e';
          _updateRow(
            i,
            stage: ListingStage.failed,
            pillLabel: '失败',
            meta: '$e',
            error: '$e',
          );
          if (!productCreated && urls.isNotEmpty) {
            await _cleanupUploadedImages(host, urls);
          }
        }
      }
    } catch (e) {
      publishHadError = true;
      publishError = '$e';
      for (var i = 0; i < publishRows.length; i++) {
        if (publishRows[i].stage == ListingStage.pending) {
          _updateRow(i, stage: ListingStage.failed, pillLabel: '失败', meta: '$e', error: '$e');
        }
      }
    }

    final statusText = publishHadError ? '部分失败（部分套装未上架）' : '已全部上架到闲鱼';
    await _saveTaskRecord(
      isDraft: false,
      statusText: statusText,
      mode: mode,
      success: !publishHadError,
    );
    isPublishing = false;
    publishFinished = true;
    unawaited(KeepAlive.stop());
    notifyListeners();
  }
}
