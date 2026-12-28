import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:book_collection/core/data/local_store.dart';
import 'package:book_collection/core/domain/description_policy.dart';
import 'package:book_collection/core/domain/grouping_policy.dart';
import 'package:book_collection/core/domain/isbn.dart';
import 'package:book_collection/core/domain/models.dart';
import 'package:book_collection/core/domain/publish_policy.dart';
import 'package:book_collection/core/imaging/image_processor.dart';
import 'package:book_collection/core/network/ai_set_info.dart';
import 'package:book_collection/core/ocr/isbn_recognizer.dart';
import 'package:book_collection/core/ocr/orientation_detector.dart';
import '../helpers/test_app.dart';

void main() {
  group('ISBN 工具', () {
    test('validates known ISBN-13s and rejects bad checksums', () {
      for (final isbn in ['9787539472072', '9787544812368', '9787510153969', '9787509409688', '9787537668064']) {
        expect(isValidIsbn13(isbn), isTrue, reason: isbn);
      }
      expect(isValidIsbn13('9787539472073'), isFalse);
      expect(isValidIsbn13('978753947207'), isFalse);
      expect(isValidIsbn13('1234567890123'), isFalse);
    });

    test('normalizes and extracts ISBN from noisy text', () {
      expect(normalizeIsbn('978-7-5394-7207-2'), '9787539472072');
      expect(extractIsbn('ISBN 978-7-5394-7207-2 定价：29.80元'), '9787539472072');
      expect(extractIsbn('没有码'), isNull);
    });
  });

  group('DescriptionPolicy', () {
    test('generated template passes and includes footer with blank line', () {
      for (final count in [2, 4, 8]) {
        final desc = DescriptionPolicy.generateTemplate(title: '十堂生命教育课', actualCount: count);
        expect(DescriptionPolicy.isValid(description: desc, actualCount: count), isTrue);
        expect(desc.contains('系列共$count本'), isTrue);
        expect(desc.endsWith('\n\n$shippingFooter'), isTrue);
      }
    });

    test('rejects structured fields, wrong count, missing blank line, missing count', () {
      final good = DescriptionPolicy.generateTemplate(title: '儿童五步学画', actualCount: 2);
      expect(DescriptionPolicy.validate(description: '【书名】儿童五步学画\n$good', actualCount: 2), isNotEmpty);
      final wrongCount = '十堂生命教育课全套10本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。$descriptionBodyTemplate\n\n$shippingFooter';
      expect(DescriptionPolicy.validate(description: wrongCount, actualCount: 8).join(), contains('实际册数'));
      final noBlank = '儿童五步学画 2 册套装，中文正版，适合亲子共读与日常阅读。\n$shippingFooter';
      expect(DescriptionPolicy.validate(description: noBlank, actualCount: 2).join(), contains('空一行'));
      final noCount = '儿童五步学画，中文正版，适合亲子共读与日常阅读，内容有趣，适合小朋友。\n\n$shippingFooter';
      expect(DescriptionPolicy.validate(description: noCount, actualCount: 2).join(), contains('册数'));
    });
  });

  group('ISBN 样图片与描述', () {
    test('没有有效 ISBN 但像 ISBN 页的图片也从套装剔除', () {
      expect(isIsbnLikeText('ISBN 97 定价：28.00元'), isTrue);
      expect(isIsbnLikeText('定价：28.00元'), isTrue);
      expect(isIsbnLikeText('儿童绘本内页文字'), isFalse);
    });

    test('OCR 只出现 ISBN 字样/定价但没有有效号码时也作为 ISBN 图剔除', () async {
      final photos = [
        for (var i = 1; i <= 3; i++)
          PhotoItem(id: 'b$i', name: '神秘书_$i.png', path: '/tmp/b$i.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(
        picker: FakePhotoPicker(photos),
        recognizer: FakeIsbnRecognizer({
          '神秘书_1.png': const IsbnRecognitionResult(ocrText: '神秘书 阳光之家'),
          '神秘书_2.png': const IsbnRecognitionResult(ocrText: '谁是胆小鬼 神秘书'),
          '神秘书_3.png': const IsbnRecognitionResult(ocrText: 'ISBN 97 定价:28.00元', isIsbnLike: true),
        }),
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.sets.single.photos.length, 2);
      expect(ctrl.sets.single.photos.any((p) => p.name.contains('_3')), isFalse);
      expect(ctrl.sets.single.description, contains('神秘书系列共2本'));
      expect(ctrl.sets.single.description, isNot(contains('本套包含')));
    });

    test('系列共N本模板不再包含书名段落，旧“全套”描述校验失败', () {
      final desc = DescriptionPolicy.generateTemplate(
        title: '十堂生命教育课',
        actualCount: 8,
        publisher: '河北少年儿童出版社',
      );
      expect(desc.contains('十堂生命教育课系列共8本'), isTrue);
      expect(desc.contains('本套包含'), isFalse);
      expect(DescriptionPolicy.validate(description: desc, actualCount: 8).isEmpty, isTrue);
      final legacy = '十堂生命教育课全套8本，中文正版。\n\n$shippingFooter';
      expect(DescriptionPolicy.validate(description: legacy, actualCount: 8), isNotEmpty);
      final legacyTitles = '$desc\n本套包含：《阳光之家》等。\n\n$shippingFooter';
      expect(DescriptionPolicy.validate(description: legacyTitles, actualCount: 8), isNotEmpty);
    });

    test('restoreTask 恢复旧任务时按 OCR 特征剔除疑似 ISBN 图', () async {
      final ctrl = await buildTestController();
      final base = await buildTestController();
      await base.openPicker();
      await base.processSelected();
      final set = base.sets.first;
      final oldPhotos = [
        ...set.photos,
        PhotoItem(
          id: 'old-isbn-like',
          name: '疑似条码.png',
          path: '/tmp/barcode.png',
          isIsbnPage: false,
          ocrText: 'ISBN 97 定价:28.00元',
        ),
      ];
      final task = TaskRecord(
        id: 'legacy-task',
        title: '旧任务',
        photoCount: oldPhotos.length,
        setCount: 1,
        publishMode: PublishMode.xianyuPublishThenDown,
        statusText: '处理完成',
        createdAt: DateTime(2026, 1, 1),
        success: false,
        sets: [set.copyWith(photos: oldPhotos)],
        isDraft: true,
      );
      ctrl.restoreTask(task);
      expect(ctrl.sets.single.photos.any((p) => p.id == 'old-isbn-like'), isFalse);
      expect(ctrl.sets.single.photos.length, set.photos.length);
    });
  });

  group('PublishPolicy', () {
    test('defaults price to 10000 cents and resolves publish mode', () {
      expect(PricePolicy.resolve(null), 10000);
      expect(PricePolicy.resolve(10000), 10000);
      expect(() => PricePolicy.resolve(0), throwsArgumentError);
      expect(PublishModePolicy.resolve(false), PublishMode.xianyuPublishThenDown);
      expect(PublishModePolicy.resolve(true), PublishMode.xianyuPublishThenDown);
      expect(PublishModePolicy.canPublishToXianyu(PublishMode.goofishOnly), isTrue);
      PublishModePolicy.assertCanPublish(PublishMode.goofishOnly);
    });
  });

  group('PhotoGroupingPolicy', () {
    test('groups 24 fixture photos into 5 sets with actual counts 2/2/8/4/8', () {
      final photos = buildFiveSetPhotos();
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 5);
      expect(groups.map((g) => g.titleHint).toList(), ['儿童五步学画', '14只老鼠', '可爱的数学', '幸福树系列', '十堂生命教育课']);
      expect(groups.map(PhotoGroupingPolicy.actualCountOf).toList(), [2, 2, 8, 4, 8]);
    });

    test('ISBN page at end is excluded from actual count', () {
      final photos = [
        PhotoItem(id: '1', name: 'A_1.png', path: ''),
        PhotoItem(id: '2', name: 'A_2.png', path: ''),
        PhotoItem(id: '3', name: 'A_isbn.png', path: ''),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(PhotoGroupingPolicy.actualCountOf(groups.single), 2);
      expect(PhotoGroupingPolicy.isIsbnPageName('A_isbn.png'), isTrue);
    });

    test('generic camera photos grouped by sequence with ISBN last (one set)', () {
      final photos = [
        for (var i = 1; i <= 5; i++) PhotoItem(id: '$i', name: 'IMG_000$i.jpg', path: ''),
        PhotoItem(id: '6', name: 'IMG_0006.jpg', path: '', isbn: '9787539472072'),
      ];
      expect(PhotoGroupingPolicy.filenamePrefix('IMG_0001.jpg'), isNull);
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(groups.single.photos.length, 6);
      expect(PhotoGroupingPolicy.actualCountOf(groups.single), 5);
    });

    test('two sets split at ISBN markers', () {
      final photos = [
        PhotoItem(id: '1', name: 'IMG_0001.jpg', path: ''),
        PhotoItem(id: '2', name: 'IMG_0002.jpg', path: ''),
        PhotoItem(id: '3', name: 'IMG_0003.jpg', path: '', isbn: '9787539472072'),
        PhotoItem(id: '4', name: 'IMG_0004.jpg', path: ''),
        PhotoItem(id: '5', name: 'IMG_0005.jpg', path: ''),
        PhotoItem(id: '6', name: 'IMG_0006.jpg', path: '', isbn: '9787544812368'),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 2);
      expect(groups[0].photos.length, 3);
      expect(groups[1].photos.length, 3);
    });

    test('no ISBN marker generic photos become one set instead of one-per-photo', () {
      final photos = [
        for (var i = 1; i <= 4; i++) PhotoItem(id: '$i', name: 'DSC_000$i.jpg', path: ''),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(groups.single.photos.length, 4);
      expect(PhotoGroupingPolicy.actualCountOf(groups.single), 4);
    });

    test('multi-book photo starts a new set even if set has no ISBN', () {
      List<PhotoItem> buildSet(int base, {required bool withIsbn}) => [
            PhotoItem(id: 'p$base', name: 'IMG_00$base.jpg', path: '', multiBookHint: true),
            PhotoItem(id: 'p${base + 1}', name: 'IMG_0${base + 1}.jpg', path: ''),
            PhotoItem(id: 'p${base + 2}', name: 'IMG_0${base + 2}.jpg', path: ''),
            if (withIsbn)
              PhotoItem(id: 'p${base + 3}', name: 'IMG_0${base + 3}.jpg', path: '', isbn: '9787539472072'),
          ];
      final photos = [
        ...buildSet(1, withIsbn: true),
        ...buildSet(5, withIsbn: true),
        ...buildSet(9, withIsbn: false),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 3);
      expect(groups[0].photos.length, 4);
      expect(groups[1].photos.length, 4);
      expect(groups[2].photos.length, 3);
    });

    test('multi-book photo carrying an ISBN does not close the new set immediately', () {
      final photos = [
        PhotoItem(id: 'a', name: 'IMG_1.jpg', path: '', multiBookHint: true, isbn: '9787539472072'),
        PhotoItem(id: 'b', name: 'IMG_2.jpg', path: ''),
        PhotoItem(id: 'c', name: 'IMG_3.jpg', path: ''),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(groups.single.photos.length, 3);
    });

    test('multi-book photos split sets even when batch has no ISBN at all', () {
      List<PhotoItem> buildSet(int base) => [
            PhotoItem(id: 'p$base', name: 'IMG_00$base.jpg', path: '', multiBookHint: true),
            PhotoItem(id: 'p${base + 1}', name: 'IMG_0${base + 1}.jpg', path: ''),
            PhotoItem(id: 'p${base + 2}', name: 'IMG_0${base + 2}.jpg', path: ''),
            PhotoItem(id: 'p${base + 3}', name: 'IMG_0${base + 3}.jpg', path: ''),
            PhotoItem(id: 'p${base + 4}', name: 'IMG_0${base + 4}.jpg', path: ''),
          ];
      final photos = [...buildSet(1), ...buildSet(6), ...buildSet(11)];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 3);
      expect(groups.every((g) => g.photos.length == 5), isTrue);
    });

    test('orphan single non-ISBN group merges into the following set', () {
      final photos = [
        PhotoItem(id: 'a', name: 'IMG_1.jpg', path: ''),
        PhotoItem(id: 'b', name: 'IMG_2.jpg', path: '', multiBookHint: true),
        PhotoItem(id: 'c', name: 'IMG_3.jpg', path: ''),
        PhotoItem(id: 'd', name: 'IMG_4.jpg', path: '', isbn: '9787539472072'),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(groups.single.photos.length, 4);
    });

    test('multiBookHint within first two photos is ignored as false positive', () {
      final photos = [
        PhotoItem(id: '1', name: 'IMG_1.jpg', path: ''),
        PhotoItem(id: '2', name: 'IMG_2.jpg', path: '', multiBookHint: true),
        PhotoItem(id: '3', name: 'IMG_3.jpg', path: ''),
        PhotoItem(id: '4', name: 'IMG_4.jpg', path: ''),
        PhotoItem(id: '5', name: 'IMG_5.jpg', path: '', isbn: '9787539472072'),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(groups.single.photos.length, 5);
    });

    test('tiny 1-2 photo fragments merge into neighbouring set', () {
      final photos = [
        PhotoItem(id: '1', name: 'IMG_1.jpg', path: ''),
        PhotoItem(id: '2', name: 'IMG_2.jpg', path: ''),
        PhotoItem(id: '3', name: 'IMG_3.jpg', path: '', multiBookHint: true),
        PhotoItem(id: '4', name: 'IMG_4.jpg', path: ''),
        PhotoItem(id: '5', name: 'IMG_5.jpg', path: ''),
        PhotoItem(id: '6', name: 'IMG_6.jpg', path: '', isbn: '9787539472072'),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 1);
      expect(groups.single.photos.length, 6);
    });

    test('手动标记起始图时按标记切分，忽略自动合影误检', () {
      final photos = [
        PhotoItem(id: '1', name: 'IMG_1.jpg', path: '', isSetStart: true),
        PhotoItem(id: '2', name: 'IMG_2.jpg', path: '', multiBookHint: true),
        PhotoItem(id: '3', name: 'IMG_3.jpg', path: ''),
        PhotoItem(id: '4', name: 'IMG_4.jpg', path: '', isSetStart: true),
        PhotoItem(id: '5', name: 'IMG_5.jpg', path: ''),
        PhotoItem(id: '6', name: 'IMG_6.jpg', path: ''),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 2);
      expect(groups[0].photos.length, 3);
      expect(groups[1].photos.length, 3);
      expect(groups[1].photos.first.id, '4');
    });

    test('手动标记后即使小组只有 1~2 张也保留，不自动合并', () {
      final photos = [
        PhotoItem(id: '1', name: 'IMG_1.jpg', path: '', isSetStart: true),
        PhotoItem(id: '2', name: 'IMG_2.jpg', path: ''),
        PhotoItem(id: '3', name: 'IMG_3.jpg', path: '', isSetStart: true),
        PhotoItem(id: '4', name: 'IMG_4.jpg', path: ''),
        PhotoItem(id: '5', name: 'IMG_5.jpg', path: ''),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 2);
      expect(groups[0].photos.length, 2);
      expect(groups[1].photos.length, 3);
    });

    test('超长单组（>10 张）自动从中间拆成两套，兜底漏检起始图', () {
      final photos = [
        for (var i = 1; i <= 12; i++) PhotoItem(id: 'ps$i', name: 'IMG_00$i.jpg', path: ''),
      ];
      final groups = PhotoGroupingPolicy.group(photos);
      expect(groups.length, 2);
      expect(groups[0].photos.length, 6);
      expect(groups[1].photos.length, 6);
    });

    test('extracts book count hints from OCR text', () {
      expect(PhotoGroupingPolicy.extractCountFromTexts(['幸福树系列 全4册']), 4);
      expect(PhotoGroupingPolicy.extractCountFromTexts(['共8本 儿童绘本']), 8);
      expect(PhotoGroupingPolicy.extractCountFromTexts(['没有数量']), isNull);
    });

    test('count extraction handles Chinese numerals and ignores inner-page noise', () {
      expect(PhotoGroupingPolicy.extractCountFromTexts(['小兔彼得和他的朋友们 全套三本']), 3);
      expect(PhotoGroupingPolicy.extractCountFromTexts(['本书共十二册']), 12);
      expect(PhotoGroupingPolicy.extractCountFromTexts(['内页第3本', '全套3本']), 3);
      expect(PhotoGroupingPolicy.extractCountFromTexts(['定价28元', '第2页 2本']), isNull);
      expect(PhotoGroupingPolicy.extractCountFromTexts(['全 8 册', '共 8 本']), 8);
    });

    test('titleCandidates prefers repeated cover/series lines and skips noise', () {
      final candidates = PhotoGroupingPolicy.titleCandidates([
        '可爱的数学\n全8册\n风吹呀吹\n定价28.00元',
        '可爱的数学\n小公主萨利',
        '可爱的数学',
      ]);
      expect(candidates, isNotEmpty);
      expect(candidates.first, '可爱的数学');
    });
  });

  group('SettingsModel', () {
    test('GitHub 仓库与分支为空时自动填入推荐默认值', () {
      final s = SettingsModel.fromJson({
        'autoPublishToXianyu': false,
        'defaultPriceCents': 10000,
        'categoryName': '童书育儿',
        'githubRepo': '',
        'githubBranch': '  ',
      });
      expect(s.githubRepo, 'wolfjin/xianyu-book-images');
      expect(s.githubBranch, 'main');
    });
  });

  group('LocalRepository', () {
    test('persists settings and tasks in memory store', () async {
      final repo = LocalRepository(MemoryKeyValueStore());
      expect((await repo.loadSettings()).autoPublishToXianyu, isFalse);
      await repo.saveSettings(const SettingsModel(autoPublishToXianyu: true, defaultPriceCents: 10000, categoryName: '童书育儿'));
      final loaded = await repo.loadSettings();
      expect(loaded.autoPublishToXianyu, isTrue);
      final tasks = [
        TaskRecord(
          id: 't1',
          title: '5 个套装 · 24 张照片',
          photoCount: 24,
          setCount: 5,
          publishMode: PublishMode.goofishOnly,
          statusText: '已保存到闲管家（未发布到闲鱼）',
          createdAt: DateTime.parse('2026-12-18T00:00:00.000Z'),
          success: true,
        ),
      ];
      await repo.saveTasks(tasks);
      final loadedTasks = await repo.loadTasks();
      expect(loadedTasks.length, 1);
      expect(loadedTasks.first.statusText, '已保存到闲管家（未发布到闲鱼）');
    });
  });

  test('JsonFileKeyValueStore writes and reads JSON file', () async {
    final dir = await Directory.systemTemp.createTemp('book-store-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = JsonFileKeyValueStore(File('${dir.path}/store.json'));
    expect(await store.readAll(), isEmpty);
    await store.writeAll({'settings': {'autoPublishToXianyu': true}});
    final data = await store.readAll();
    expect((data['settings'] as Map)['autoPublishToXianyu'], isTrue);
  });

  test('initialize loads local settings/tasks immediately without network', () async {
    final store = MemoryKeyValueStore();
    await LocalRepository(store).saveSettings(
      const SettingsModel(autoPublishToXianyu: true, defaultPriceCents: 10000, categoryName: '童书育儿'),
    );
    final ctrl = await buildTestController(store: store);
    expect(ctrl.settings.autoPublishToXianyu, isTrue);
  });

  test('rotationFromLineAngles maps ML Kit line angles to clockwise rotation', () {
    expect(rotationFromLineAngles(const [
      OrientationTextLine(text: '书名', confidence: 0.9, width: 100, height: 20, angle: 0),
      OrientationTextLine(text: '作者', confidence: 0.8, width: 80, height: 20, angle: 2),
    ]), 0);
    expect(rotationFromLineAngles(const [
      OrientationTextLine(text: '书名', confidence: 0.9, width: 20, height: 100, angle: 90),
    ]), 270);
    expect(rotationFromLineAngles(const [
      OrientationTextLine(text: '书名', confidence: 0.9, width: 20, height: 100, angle: -90),
    ]), 90);
    expect(rotationFromLineAngles(const [
      OrientationTextLine(text: '书名', confidence: 0.9, width: 100, height: 20, angle: 180),
    ]), 180);
    expect(rotationFromLineAngles(const [
      OrientationTextLine(text: '书名', confidence: 0.9, width: 100, height: 20),
    ]), isNull);
  });

  test('orientation scoring picks horizontal text lines', () {
    final horizontal = scoreOrientationLines(const [
      OrientationTextLine(text: '儿童五步学画', confidence: 0.9, width: 200, height: 30),
      OrientationTextLine(text: '湖北美术出版社', confidence: 0.9, width: 180, height: 28),
    ]);
    final vertical = scoreOrientationLines(const [
      OrientationTextLine(text: '儿童五步学画', confidence: 0.9, width: 30, height: 200),
      OrientationTextLine(text: '湖北美术出版社', confidence: 0.9, width: 28, height: 180),
    ]);
    expect(horizontal, greaterThan(vertical * 5));
  });

  test('controller passes detected orientation to image processor', () async {
    final processor = FakeImageProcessor();
    final detector = FakeOrientationDetector(90);
    final ctrl = await buildTestController(
      processor: processor,
      orientationDetector: detector,
      picker: FakePhotoPicker([PhotoItem(id: 'o1', name: '儿童五步学画_1.png', path: '/tmp/o.png', bytes: kTinyPng)]),
    );
    await ctrl.openPicker();
    await ctrl.processSelected();
    expect(detector.calls, 1);
    expect(processor.rotations.single, 90);
  });

  test('6 张通用命名照片按顺序 + 最后一张 ISBN 归为一个套装', () async {
    final photos = [
      for (var i = 1; i <= 5; i++) PhotoItem(id: 's$i', name: 'IMG_000$i.jpg', path: '/tmp/$i.png', bytes: kTinyPng),
      PhotoItem(id: 's6', name: 'IMG_0006.jpg', path: '/tmp/6.png', bytes: kTinyPng),
    ];
    final ctrl = await buildTestController(
      picker: FakePhotoPicker(photos),
      recognizer: FakeIsbnRecognizer({
        'IMG_0006.jpg': const IsbnRecognitionResult(isbn: '9787539472072'),
      }),
    );
    await ctrl.openPicker();
    await ctrl.processSelected();
    expect(ctrl.sets.length, 1);
    expect(ctrl.sets.first.photos.length, 5, reason: '识别出 ISBN 的图片应从套装照片中剔除');
    expect(ctrl.sets.first.photos.any((p) => p.isbn != null), isFalse);
    expect(ctrl.sets.first.isbn, '9787539472072');
    expect(ctrl.sets.first.actualCount, 5);
  });

  test('processedDir 模式下处理图写入临时文件并用于上传，避免内存堆积', () async {
    final dir = await Directory.systemTemp.createTemp('book-processed-test-');
    addTearDown(() => dir.delete(recursive: true));
    final host = FakeImageHost();
    final xianyu = FakeXianyuApi();
    final ctrl = await buildTestController(
      xianyu: xianyu,
      imageHost: host,
      processedDir: dir,
      picker: FakePhotoPicker([PhotoItem(id: 'file1', name: '儿童五步学画_1.png', path: '/tmp/not-used.png', bytes: kTinyPng)]),
    );
    await ctrl.openPicker();
    await ctrl.processSelected();
    expect(ctrl.previews.single.processedPath, isNotNull);
    expect(File(ctrl.previews.single.processedPath!).existsSync(), isTrue);
    expect(ctrl.previews.single.processedBytes, isNull);
    await ctrl.startPublish();
    expect(host.uploadCalls, 1);
    expect(host.uploadSizes.single, greaterThan(0));
    expect(xianyu.createProductCalls, 1);
  });

  test('手动把后一套并入上一套后，照片与册数合并', () async {
    final photos = [
      for (var i = 1; i <= 8; i++) PhotoItem(id: 'm$i', name: 'IMG_000$i.jpg', path: '/tmp/$i.png', bytes: kTinyPng),
    ];
    final ctrl = await buildTestController(
      picker: FakePhotoPicker(photos),
      recognizer: FakeIsbnRecognizer({
        'IMG_0004.jpg': const IsbnRecognitionResult(isbn: '9787539472072'),
        'IMG_0008.jpg': const IsbnRecognitionResult(isbn: '9787544812368'),
      }),
    );
    await ctrl.openPicker();
    await ctrl.processSelected();
    expect(ctrl.sets.length, 2);
    final err = ctrl.mergeSetWithPrevious(ctrl.sets[1].id);
    expect(err, isNull);
    expect(ctrl.sets.length, 1);
    expect(ctrl.sets.single.photos.length, 6, reason: '合并后也应剔除 ISBN 图');
    expect(ctrl.sets.single.actualCount, 6);
  });

  test('AI 辅助分组：按大模型返回重新生成套装', () async {
    final photos = [
      for (var i = 1; i <= 6; i++) PhotoItem(id: 'a$i', name: 'IMG_000$i.jpg', path: '/tmp/$i.png', bytes: kTinyPng),
    ];
    final grouping = FakeGroupingOptimizer([
      [0, 1, 2],
      [3, 4, 5],
    ]);
    final ctrl = await buildTestController(
      picker: FakePhotoPicker(photos),
      recognizer: FakeIsbnRecognizer({
        'IMG_0006.jpg': const IsbnRecognitionResult(isbn: '9787539472072'),
      }),
      aiGroupingOptimizer: grouping,
    );
    await ctrl.openPicker();
    await ctrl.processSelected();
    expect(ctrl.sets.length, 1);
    final err = await ctrl.groupWithAi();
    expect(err, isNull);
    expect(grouping.calls, 1);
    expect(ctrl.sets.length, 2);
    expect(ctrl.sets[0].photos.length, 3);
    expect(ctrl.sets[1].photos.length, 2, reason: '包含 ISBN 图的组会剔除该图');
  });

  test('套装手动向右旋转 90° 更新所有照片方向', () async {
    final ctrl = await buildTestController();
    await ctrl.openPicker();
    await ctrl.processSelected();
    final set = ctrl.sets.first;
    expect(set.photos.first.rotationDeg, 0);
    final err = await ctrl.rotateSet(set.id, 90);
    expect(err, isNull);
    expect(ctrl.sets.first.photos.every((p) => p.rotationDeg == 90), isTrue);
    expect(ctrl.previews.where((p) => set.photos.any((sp) => sp.id == p.id)).every((p) => p.rotationDeg == 90), isTrue);
  });

  test('AI 描述：处理流程末尾自动生成；手动优化保留兜底能力', () async {
    final optimizer = FakeDescriptionOptimizer();
    final ctrl = await buildTestController(aiOptimizer: optimizer);
    await ctrl.openPicker();
    await ctrl.processSelected();
    expect(ctrl.sets.length, 5);
    expect(optimizer.calls, 5, reason: '处理流程末尾应自动为每套生成描述');
    expect(ctrl.sets.first.description, contains('系列共2本'));
    expect(ctrl.sets.first.description, contains(shippingFooter));
    final err = await ctrl.optimizeAllDescriptions();
    expect(err, isNull);
    expect(optimizer.calls, 10);

    final badOptimizer = FakeDescriptionOptimizer(valid: false);
    final ctrl2 = await buildTestController(aiOptimizer: badOptimizer);
    await ctrl2.openPicker();
    await ctrl2.processSelected();
    expect(badOptimizer.calls, 5);
    final before = ctrl2.sets.first.description;
    expect(before, contains('系列共2本'), reason: 'AI 结果不合法时保留默认模板');
    final err2 = await ctrl2.optimizeSetDescription(ctrl2.sets.first.id);
    expect(err2, isNotNull);
    expect(ctrl2.sets.first.description, before);
  });

  group('大模型查 ISBN', () {
    test('无本地 ISBN 时优先用大模型，失败再回退公开查找', () async {
      final photos = [
        for (var i = 1; i <= 2; i++)
          PhotoItem(id: 'm$i', name: '神秘书_$i.png', path: '/tmp/神秘书_$i.png', bytes: kTinyPng),
      ];
      final recognizer = FakeIsbnRecognizer({
        '神秘书_1.png': const IsbnRecognitionResult(ocrText: '神秘书 儿童绘本'),
        '神秘书_2.png': const IsbnRecognitionResult(ocrText: '神秘书 内页'),
      });
      final aiLookup = FakeIsbnLookup(candidates: const [
        IsbnCandidate(isbn: '9787539472072', title: '神秘书', author: '王翠', publisher: '湖北美术出版社', confidence: 0.7),
      ]);
      final publicLookup = FakeIsbnLookup(candidates: const [
        IsbnCandidate(isbn: '9787544812368', title: '神秘书', author: '作者', publisher: '出版社', confidence: 0.8),
      ]);
      final ctrl = await buildTestController(
        lookup: publicLookup,
        aiIsbnLookup: aiLookup,
        picker: FakePhotoPicker(photos),
        recognizer: recognizer,
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.sets.single.isbn, '9787539472072');
      expect(ctrl.sets.single.isbnSource, 'AI_LOOKUP');
      expect(aiLookup.lookupCalls, 1);
      expect(publicLookup.lookupCalls, 0, reason: '大模型查到后不再调用公开数据源');

      aiLookup.fail = true;
      final ctrl2 = await buildTestController(
        lookup: publicLookup,
        aiIsbnLookup: aiLookup,
        picker: FakePhotoPicker(photos),
        recognizer: recognizer,
      );
      await ctrl2.openPicker();
      await ctrl2.processSelected();
      expect(ctrl2.sets.single.isbn, '9787544812368');
      expect(ctrl2.sets.single.isbnSource, 'EXTERNAL_LOOKUP');
      expect(publicLookup.lookupCalls, 1, reason: '大模型失败时继续走公开查找');
    });
  });

  group('整体照画面册数', () {
    test('优先采用整体照画面识别出的册数，不被 OCR/大模型覆盖', () async {
      final hints = List<int?>.filled(24, null);
      hints[0] = 6;
      hints[2] = 3;
      hints[4] = 4;
      hints[12] = 8;
      hints[20] = 9;
      final processor = FakeImageProcessor(bookCountHints: hints);
      final estimator = FakeBookCountEstimator(7);
      final ctrl = await buildTestController(
        processor: processor,
        aiCountEstimator: estimator,
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.sets.map((s) => s.actualCount).toList(), [6, 3, 4, 8, 9]);
      expect(estimator.calls, 0, reason: '画面可数清时不再调用大模型猜册数');
      expect(ctrl.sets.first.description, contains('系列共6本'));
    });
  });

  group('大模型识别套装册数', () {
    test('OCR 没有册数提示时调用大模型识别，失败则回退按图数量', () async {
      final estimator = FakeBookCountEstimator(7);
      final ctrl = await buildTestController(aiCountEstimator: estimator);
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(estimator.calls, 5);
      expect(ctrl.sets.first.actualCount, 7);
      expect(ctrl.sets.first.description, contains('系列共7本'));

      final failing = FakeBookCountEstimator(null);
      final ctrl2 = await buildTestController(aiCountEstimator: failing);
      await ctrl2.openPicker();
      await ctrl2.processSelected();
      expect(failing.calls, 5);
      expect(ctrl2.sets.map((s) => s.actualCount).toList(), [2, 2, 8, 4, 8]);
    });

    test('OCR 已识别到明确册数时不再调用大模型', () async {
      final estimator = FakeBookCountEstimator(9);
      final photos = [
        for (var i = 1; i <= 4; i++)
          PhotoItem(id: 'k$i', name: '小兔彼得_$i.png', path: '/tmp/k$i.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(
        aiCountEstimator: estimator,
        picker: FakePhotoPicker(photos),
        recognizer: FakeIsbnRecognizer({
          '小兔彼得_1.png': const IsbnRecognitionResult(ocrText: '小兔彼得和他的朋友们 全套3本', isbn: '9787539472072'),
        }),
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(estimator.calls, 0);
      expect(ctrl.sets.single.actualCount, 3);
    });
  });

  group('套装勾选与任务删除', () {
    test('可只发布勾选的套装', () async {
      final xianyu = FakeXianyuApi();
      final host = FakeImageHost();
      final ctrl = await buildTestController(xianyu: xianyu, imageHost: host);
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.selectedSetCount, 5);
      for (final id in ['set-2', 'set-3', 'set-4', 'set-5']) {
        ctrl.toggleSetSelection(id);
      }
      expect(ctrl.selectedSetCount, 1);
      await ctrl.startPublish();
      expect(xianyu.createProductCalls, 1);
      expect(host.uploadCalls, 1);
      expect(host.deleteCalls, 1);
      expect(ctrl.tasks.first.succeededSetIds, ['set-1']);
      expect(ctrl.selectedSetCount, 1);
    });

    test('可删除历史任务', () async {
      final store = MemoryKeyValueStore();
      final ctrl = await buildTestController(store: store);
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.tasks.length, 1);
      final id = ctrl.tasks.first.id;
      await ctrl.deleteTask(id);
      expect(ctrl.tasks, isEmpty);
      final ctrl2 = await buildTestController(store: store);
      expect(ctrl2.tasks, isEmpty);
    });
  });

  group('任务保存与恢复', () {
    test('处理完成后自动保存任务，可恢复编辑并重新发布', () async {
      final dir = await Directory.systemTemp.createTemp('book-task-test-');
      addTearDown(() => dir.delete(recursive: true));
      final store = MemoryKeyValueStore();
      final xianyu = FakeXianyuApi();
      final host = FakeImageHost();
      final ctrl = await buildTestController(
        store: store,
        xianyu: xianyu,
        imageHost: host,
        processedDir: dir,
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.tasks.length, 1);
      expect(ctrl.tasks.first.isDraft, isTrue);
      expect(ctrl.tasks.first.sets.length, 5);
      expect(ctrl.tasks.first.sets.first.photos.first.processedPath, isNotNull);

      expect(ctrl.updateSet(setId: ctrl.sets.first.id, title: '改过的标题'), isNull);
      final saveErr = await ctrl.saveCurrentTask();
      expect(saveErr, isNull);

      final ctrl2 = await buildTestController(
        store: store,
        xianyu: xianyu,
        imageHost: host,
        processedDir: dir,
      );
      expect(ctrl2.tasks, isNotEmpty);
      final task = ctrl2.tasks.first;
      expect(task.sets.first.title, '改过的标题');
      ctrl2.restoreTask(task);
      expect(ctrl2.sets.length, 5);
      expect(ctrl2.sets.first.title, '改过的标题');
      expect(File(ctrl2.sets.first.photos.first.processedPath!).existsSync(), isTrue);
      expect(ctrl2.setPhotoCount, 19);

      await ctrl2.startPublish();
      expect(ctrl2.publishHadError, isFalse);
      expect(ctrl2.tasks.length, 1, reason: '重新发布更新同一个任务而不是新增记录');
      expect(ctrl2.tasks.first.isDraft, isFalse);
      expect(ctrl2.tasks.first.statusText, '已全部上架到闲鱼');
      expect(ctrl2.tasks.first.succeededSetIds.length, 5);
    });

    test('恢复部分失败任务时只重试未完成的套装', () async {
      final dir = await Directory.systemTemp.createTemp('book-retry-test-');
      addTearDown(() => dir.delete(recursive: true));
      final xianyu = FakeXianyuApi();
      final host = FakeImageHost();
      final ctrl = await buildTestController(xianyu: xianyu, imageHost: host, processedDir: dir);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final base = ctrl.tasks.first;
      final partial = TaskRecord(
        id: base.id,
        title: base.title,
        photoCount: base.photoCount,
        setCount: base.setCount,
        publishMode: PublishMode.goofishOnly,
        statusText: '部分失败（仅保存闲管家）',
        createdAt: base.createdAt,
        success: false,
        sets: base.sets,
        succeededSetIds: const ['set-1', 'set-2'],
        isDraft: false,
      );
      ctrl.restoreTask(partial);
      expect(ctrl.pendingPublishCount, 3);
      expect(ctrl.hasCompletedSets, isTrue);
      expect(ctrl.selectedSetCount, 3, reason: '恢复任务默认只勾选未完成的套装');
      await ctrl.startPublish();
      expect(xianyu.createProductCalls, 3);
      expect(host.uploadCalls, 17);
      expect(ctrl.publishRows.every((r) => r.stage == ListingStage.onSale), isTrue);
      expect(ctrl.tasks.first.succeededSetIds.length, 5);
    });
  });

  group('手动编辑与移除图片', () {
    test('removePhotoFromSet 移除图片并保存任务，最后一张拒绝移除', () async {
      final store = MemoryKeyValueStore();
      final photos = [
        PhotoItem(id: 'm1', name: 'IMG_m1.jpg', path: '/tmp/m1.png', bytes: kTinyPng),
        PhotoItem(id: 'm2', name: 'IMG_m2.jpg', path: '/tmp/m2.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(store: store, picker: FakePhotoPicker(photos));
      await ctrl.openPicker();
      await ctrl.processSelected();
      final setId = ctrl.sets.single.id;
      expect(ctrl.sets.single.photos.length, 2);
      expect(ctrl.removePhotoFromSet(setId: setId, photoId: 'm1'), isNull);
      expect(ctrl.sets.single.photos.map((p) => p.id).toList(), ['m2']);
      expect(ctrl.previews.any((p) => p.id == 'm1'), isFalse);
      expect(ctrl.removePhotoFromSet(setId: setId, photoId: 'm2'), contains('至少保留'));
      expect(ctrl.sets.single.photos.length, 1);
      expect(await ctrl.saveCurrentTask(), isNull);
      final saved = ctrl.tasks.first.sets.single.photos;
      expect(saved.map((p) => p.id).toList(), ['m2']);
    });

    test('addPhotosToSet 从本地图片库添加图片、处理后追加并保存任务', () async {
      final picker = FakePhotoPicker([
        PhotoItem(id: 'm1', name: 'IMG_m1.jpg', path: '/tmp/m1.png', bytes: kTinyPng),
      ]);
      final processor = FakeImageProcessor();
      final store = MemoryKeyValueStore();
      final ctrl = await buildTestController(store: store, processor: processor, picker: picker);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final setId = ctrl.sets.single.id;
      final callsBefore = processor.calls;
      picker.photos = [
        PhotoItem(id: 'new1', name: 'IMG_new1.jpg', path: '/tmp/new1.png', bytes: kTinyPng),
        PhotoItem(id: 'new2', name: 'IMG_new2.jpg', path: '/tmp/new2.png', bytes: kTinyPng),
      ];
      final res = await ctrl.addPhotosToSet(setId);
      expect(res.ok, isTrue);
      expect(res.added, 2);
      expect(processor.calls, callsBefore + 2);
      expect(ctrl.sets.single.photos.map((p) => p.id).toList(), ['m1', 'new1', 'new2']);
      expect(ctrl.sets.single.photos.last.processedBytes, isNotNull);
      expect(ctrl.tasks.first.sets.single.photos.map((p) => p.id).toList(), contains('new2'));

      picker.photos = [];
      final canceled = await ctrl.addPhotosToSet(setId);
      expect(canceled.ok, isTrue);
      expect(canceled.added, 0);
      final missing = await ctrl.addPhotosToSet('missing');
      expect(missing.ok, isFalse);
      expect(missing.error, contains('不存在'));
    });

    test('editPhoto 传递旋转/裁剪/提亮参数并更新照片与任务', () async {
      final processor = FakeImageProcessor();
      final store = MemoryKeyValueStore();
      final photos = [
        PhotoItem(id: 'e1', name: 'IMG_e1.jpg', path: '/tmp/e1.png', bytes: kTinyPng),
        PhotoItem(id: 'e2', name: 'IMG_e2.jpg', path: '/tmp/e2.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(store: store, processor: processor, picker: FakePhotoPicker(photos));
      await ctrl.openPicker();
      await ctrl.processSelected();
      final setId = ctrl.sets.single.id;
      final photoId = ctrl.sets.single.photos.first.id;
      final err = await ctrl.editPhoto(
        setId: setId,
        photoId: photoId,
        rotationDeltaDeg: 90,
        cropLeft: 0.1,
        cropTop: 0.2,
        cropRight: 0.9,
        cropBottom: 0.8,
        gamma: 1.4,
      );
      expect(err, isNull);
      expect(processor.editCalls, 1);
      expect(processor.lastEditRotationDelta, 90);
      expect(processor.lastEditCrop, [0.1, 0.2, 0.9, 0.8]);
      expect(processor.lastEditGamma, 1.4);
      final updated = ctrl.sets.single.photos.first;
      expect(updated.rotationDeg, 90);
      expect(updated.processedBytes, isNotNull);
      expect(ctrl.tasks.first.sets.single.photos.first.rotationDeg, 90);
    });
  });

  group('描述标题行清理', () {
    test('stripLeadingTitleLine 只去掉单独的标题行，保留正文第一句', () {
      const body = '插图精美，故事生动有趣，亲子共读很合适。内页干净，无涂画破损，保存很好。';
      final withTitle = '小屁孩日记\n小屁孩日记系列共2本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。\n$body\n\n$shippingFooter';
      final cleaned = DescriptionPolicy.stripLeadingTitleLine('小屁孩日记', withTitle);
      expect(cleaned.startsWith('小屁孩日记系列共2本'), isTrue);
      const normal = '小屁孩日记系列共2本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。\n$body\n\n$shippingFooter';
      expect(DescriptionPolicy.stripLeadingTitleLine('小屁孩日记', normal), normal);
    });

    test('AI 返回描述带单独标题行时自动清理', () async {
      final enricher = FakeSetInfoEnricher(
        builder: (set) => SetInfoResult(
          title: '小屁孩日记',
          bookCount: 2,
          description: '小屁孩日记\n小屁孩日记系列共2本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter',
        ),
      );
      final ctrl = await buildTestController(aiSetInfoEnricher: enricher);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final set = ctrl.sets.first;
      expect(set.description.startsWith('小屁孩日记系列共2本'), isTrue);
      expect(DescriptionPolicy.isValid(description: set.description, actualCount: 2), isTrue);
    });
  });

  group('AI 套装信息与描述', () {
    test('AI 看图+ISBN 更新标题/作者/出版社/适龄和描述', () async {
      final enricher = FakeSetInfoEnricher();
      final ctrl = await buildTestController(aiSetInfoEnricher: enricher);
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(enricher.calls, 5);
      final set = ctrl.sets.first;
      expect(set.title, '新系列');
      expect(set.author, '新作者');
      expect(set.publisher, '新出版社');
      expect(set.ageRange, '4-8');
      expect(set.description, contains('新系列共2本'));
      expect(set.description, contains('新出版社正版'));
      expect(set.description, contains('适合4-8岁小朋友阅读'));
      expect(DescriptionPolicy.isValid(description: set.description, actualCount: 2), isTrue);
    });

    test('AI 描述不合法时保留校正后的标题/适龄并回退模板', () async {
      final enricher = FakeSetInfoEnricher(
        builder: (set) => const SetInfoResult(
          title: '正确系列',
          author: '作者甲',
          publisher: '出版社乙',
          ageRange: '5-7',
          description: '乱写的描述',
        ),
      );
      final ctrl = await buildTestController(aiSetInfoEnricher: enricher);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final set = ctrl.sets.first;
      expect(set.title, '正确系列');
      expect(set.author, '作者甲');
      expect(set.publisher, '出版社乙');
      expect(set.ageRange, '5-7');
      expect(set.description, contains('正确系列共2本'));
      expect(set.description, contains('适合5-7岁小朋友阅读'));
      expect(set.description, contains(descriptionBodyTemplate));
      expect(DescriptionPolicy.isValid(description: set.description, actualCount: 2), isTrue);
    });

    test('AI 按套装图数出的册数覆盖原册数并写入描述', () async {
      final enricher = FakeSetInfoEnricher(
        builder: (set) => SetInfoResult(
          title: '数数系列',
          author: '作者甲',
          publisher: '出版社乙',
          ageRange: '3-6',
          bookCount: 7,
          description: DescriptionPolicy.generateTemplate(
            title: '数数系列',
            actualCount: 7,
            author: '作者甲',
            publisher: '出版社乙',
            ageRange: '3-6',
          ),
        ),
      );
      final ctrl = await buildTestController(aiSetInfoEnricher: enricher);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final set = ctrl.sets.first;
      expect(set.actualCount, 7);
      expect(set.description, contains('数数系列共7本'));
      expect(DescriptionPolicy.isValid(description: set.description, actualCount: 7), isTrue);
    });

    test('AI 册数与描述中的旧册数不一致时按新册数重建描述', () async {
      final enricher = FakeSetInfoEnricher(
        builder: (set) => SetInfoResult(
          title: '数数系列',
          bookCount: 6,
          ageRange: '4-8',
          description: DescriptionPolicy.generateTemplate(
            title: '数数系列',
            actualCount: set.actualCount,
            ageRange: '4-8',
          ),
        ),
      );
      final ctrl = await buildTestController(aiSetInfoEnricher: enricher);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final set = ctrl.sets.first;
      expect(set.actualCount, 6);
      expect(set.description, contains('数数系列共6本'));
      expect(set.description, contains('适合4-8岁小朋友阅读'));
      expect(DescriptionPolicy.isValid(description: set.description, actualCount: 6), isTrue);
    });

    test('AI 描述重复“系列系列”会被规范化', () async {
      final enricher = FakeSetInfoEnricher(
        builder: (set) => SetInfoResult(
          title: '幸福树系列',
          author: '大卫·麦基',
          publisher: '长江少年儿童出版社',
          ageRange: '3-8',
          description: '幸福树系列系列共${set.actualCount}本，长江少年儿童出版社正版，大卫·麦基经典绘本，适合3-8岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter',
        ),
      );
      final ctrl = await buildTestController(aiSetInfoEnricher: enricher);
      await ctrl.openPicker();
      await ctrl.processSelected();
      final set = ctrl.sets.first;
      expect(set.title, '幸福树系列');
      expect(set.description, contains('幸福树系列共2本'));
      expect(set.description, isNot(contains('系列系列')));
      expect(DescriptionPolicy.isValid(description: set.description, actualCount: 2), isTrue);
    });

    test('待确认 ISBN 可由 AI 从图片/版权信息补全', () async {
      final enricher = FakeSetInfoEnricher(
        builder: (set) => SetInfoResult(
          title: '小兔彼得',
          author: '毕翠克丝·波特',
          publisher: '安徽教育出版社',
          isbn: '9787539472072',
          ageRange: '3-9',
          description: DescriptionPolicy.generateTemplate(
            title: '小兔彼得',
            actualCount: set.actualCount,
            author: '毕翠克丝·波特',
            publisher: '安徽教育出版社',
            ageRange: '3-9',
          ),
        ),
      );
      final photos = [
        for (var i = 1; i <= 2; i++)
          PhotoItem(id: 'ii$i', name: 'IMG_ii$i.jpg', path: '/tmp/ii$i.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(
        aiSetInfoEnricher: enricher,
        picker: FakePhotoPicker(photos),
        recognizer: FakeIsbnRecognizer({}),
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      final set = ctrl.sets.single;
      expect(set.isbn, '9787539472072');
      expect(set.isbnPending, isFalse);
      expect(set.isbnSource, 'AI_VISION');
    });
  });

  group('AI 视觉规划旋转/裁剪/分组', () {
    test('使用 AI 旋转与裁剪框，方向校验补转后更新照片', () async {
      final processor = FakeImageProcessor();
      final vision = FakeVisionPlanner(
        rotationDeg: 90,
        crop: const NormalizedCrop(0.1, 0.2, 0.9, 0.8),
        corrections: const [180, 0],
      );
      final photos = [
        PhotoItem(id: 'v1', name: 'IMG_v1.jpg', path: '/tmp/v1.png', bytes: kTinyPng),
        PhotoItem(id: 'v2', name: 'IMG_v2.jpg', path: '/tmp/v2.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(
        processor: processor,
        visionPlanner: vision,
        picker: FakePhotoPicker(photos),
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(vision.planCalls, 2);
      expect(vision.verifyCalls, 3);
      expect(processor.plannedRotations, [90, 270, 90]);
      expect(processor.plannedCrops.every((c) => c != null), isTrue);
      expect(processor.plannedCrops.first!.left, 0.1);
      expect(ctrl.sets.single.photos.length, 2);
      expect(ctrl.sets.single.photos.first.rotationDeg, 270);
      expect(ctrl.sets.single.photos.last.rotationDeg, 90);
    });

    test('AI 分组结果直接用于生成套装', () async {
      final processor = FakeImageProcessor();
      final vision = FakeVisionPlanner(groups: const [
        [0, 1],
        [2, 3],
      ]);
      final photos = [
        for (var i = 1; i <= 4; i++)
          PhotoItem(id: 'g$i', name: 'IMG_g$i.jpg', path: '/tmp/g$i.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(
        processor: processor,
        visionPlanner: vision,
        picker: FakePhotoPicker(photos),
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(vision.groupCalls, 1);
      expect(vision.lastGroupInputs!.length, 4);
      expect(ctrl.sets.length, 2);
      expect(ctrl.sets[0].photos.map((p) => p.id).toList(), ['g1', 'g2']);
      expect(ctrl.sets[1].photos.map((p) => p.id).toList(), ['g3', 'g4']);
    });

    test('AI 规划连续失败时自动回退本地旋转裁剪与本地分组', () async {
      final processor = FakeImageProcessor();
      final vision = FakeVisionPlanner(failPlan: true, failGroup: true);
      final photos = [
        for (var i = 1; i <= 4; i++)
          PhotoItem(id: 'f$i', name: 'IMG_f$i.jpg', path: '/tmp/f$i.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(
        processor: processor,
        visionPlanner: vision,
        picker: FakePhotoPicker(photos),
      );
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(vision.planCalls, 2, reason: '连续两次失败后停止调用视觉模型');
      expect(vision.verifyCalls, 0);
      expect(vision.groupCalls, 0);
      expect(processor.plannedCrops.every((c) => c == null), isTrue);
      expect(ctrl.sets, isNotEmpty);
    });
  });

  group('发品轮询容错', () {
    test('发布后 detail 查询短暂失败会继续轮询并成功上架', () async {
      final xianyu = FakeXianyuApi()..detailFailuresRemaining = 2;
      final ctrl = await buildTestController(xianyu: xianyu);
      await ctrl.openPicker();
      await ctrl.processSelected();
      ctrl.selectAllSets();
      await ctrl.startPublish();
      expect(ctrl.publishHadError, isFalse);
      expect(xianyu.publishCalls, 5);
      expect(xianyu.detailCalls, 7);
      expect(ctrl.tasks.first.statusText, '已全部上架到闲鱼');
    });
  });

  group('手动编辑与移除图片（补充）', () {
    test('saveSetImagesToLocal 保存整套原图并可返回位置', () async {
      final saver = FakeImageSaver();
      final photos = [
        PhotoItem(id: 's1', name: 'IMG_s1.jpg', path: '/tmp/s1.png', bytes: kTinyPng),
        PhotoItem(id: 's2', name: 'IMG_s2.jpg', path: '/tmp/s2.png', bytes: kTinyPng),
      ];
      final ctrl = await buildTestController(imageSaver: saver, picker: FakePhotoPicker(photos));
      await ctrl.openPicker();
      await ctrl.processSelected();
      final setId = ctrl.sets.single.id;
      final res = await ctrl.saveSetImagesToLocal(setId);
      expect(res.ok, isTrue);
      expect(res.saved, 2);
      expect(saver.filenames.length, 2);
      expect(saver.filenames[0], endsWith('_1.jpg'));
      expect(res.location, contains('Pictures/书集'));
      final original = await ctrl.saveSetImagesToLocal(setId, original: true);
      expect(original.ok, isTrue);
      expect(original.saved, 2);
      expect(saver.filenames.length, 4);
      expect(saver.filenames[2], contains('原图_1.jpg'));
      expect(saver.sizes.last, kTinyPng.length);
      final missing = await ctrl.saveSetImagesToLocal('missing');
      expect(missing.ok, isFalse);
      expect(missing.error, contains('不存在'));
    });
  });

  group('updateSet 校验', () {
    test('rejects invalid ISBN and wrong description count; accepts valid edit', () async {
      final ctrl = await buildTestController();
      await ctrl.openPicker();
      await ctrl.processSelected();
      expect(ctrl.sets.length, 5);
      final set = ctrl.sets.first;
      expect(ctrl.updateSet(setId: set.id, isbn: '123'), contains('ISBN'));
      expect(ctrl.updateSet(setId: set.id, actualCount: 2, description: '全套10册，没有空行'), isNotNull);
      expect(ctrl.updateSet(setId: set.id, actualCount: 3), isNull);
      expect(ctrl.sets.first.actualCount, 3);
      expect(ctrl.sets.first.description, contains('系列共3本'));
    });
  });
}

// JsonFileKeyValueStore 持久化覆盖（不依赖平台插件）
