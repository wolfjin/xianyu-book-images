import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:book_collection/core/data/app_controller.dart';
import 'package:book_collection/core/domain/models.dart';
import 'package:book_collection/core/imaging/image_processor.dart';
import 'package:book_collection/core/ocr/isbn_recognizer.dart';
import 'package:book_collection/main.dart';
import '../helpers/test_app.dart';

Future<void> _pumpApp(WidgetTester tester, AppController controller) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(BookCollectionApp(controller: controller));
  await tester.pumpAndSettle();
}

Future<void> _runToReview(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('home-select-button')));
  await tester.pumpAndSettle();
  // 系统相册已多选，回到 App 默认全选，无需再点“全选”
  await tester.tap(find.byKey(const Key('start-process-btn')));
  await tester.pumpAndSettle();
}

Future<void> _runToDone(WidgetTester tester) async {
  await _runToReview(tester);
  await tester.tap(find.byKey(const Key('review-cta-btn')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('TC-UI-001/002 首页无品牌段、无重复设置入口；发布方式固定为正式发布到闲鱼', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);

    expect(find.text('个人图书整理'), findsNothing);
    expect(find.text('书集'), findsNothing);
    expect(find.textContaining('把图书照片'), findsOneWidget);
    expect(find.text('选择本地照片'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.byKey(const Key('home-mode-pill')), findsOneWidget);
    expect(find.text('正式发布到闲鱼'), findsNWidgets(2));

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('自动上架到闲鱼'), findsNothing);
    expect(find.byKey(const Key('auto-publish-switch')), findsNothing);
    expect(find.text('完成通知'), findsOneWidget);
  });

  testWidgets('TC-PICK 选图自动全选、托盘移除/清空/全选', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);

    await tester.tap(find.byKey(const Key('home-select-button')));
    await tester.pumpAndSettle();

    expect(find.text('选择照片'), findsWidgets);
    // 系统相册选择返回后默认全部选中，无需再次点全选
    expect(find.text('已选 24 张'), findsOneWidget);
    expect(find.text('开始整理（24 张）'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);
    expect(find.byKey(const Key('reselect-btn')), findsOneWidget);
    expect(find.text('最近项目'), findsNothing);
    expect(find.textContaining('历史照片'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('remove-p1')));
    await tester.pump();
    expect(find.text('已选 23 张'), findsOneWidget);
    expect(find.text('开始整理（23 张）'), findsOneWidget);

    await tester.tap(find.byKey(const Key('clear-selection-btn')));
    await tester.pump();
    expect(find.text('已选 0 张'), findsOneWidget);
    expect(find.text('选择照片后开始'), findsOneWidget);

    await tester.tap(find.byKey(const Key('select-all-btn')));
    await tester.pump();
    expect(find.text('已选 24 张'), findsOneWidget);
  });

  testWidgets('E2E-01 点击发布即通过闲管家正式上架到闲鱼，不再只保存待发布', (tester) async {
    final xianyu = FakeXianyuApi();
    final host = FakeImageHost();
    final lookup = FakeIsbnLookup();
    final controller = await buildTestController(xianyu: xianyu, imageHost: host, lookup: lookup);
    await _pumpApp(tester, controller);

    await _runToReview(tester);
    expect(find.byKey(const Key('review-page')), findsOneWidget);
    expect(find.byKey(const Key('review-set-count')), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.textContaining('ISBN 9787539472072'), findsOneWidget);
    expect(find.text('童书育儿 · 全新 · ¥100/套'), findsNWidgets(5));
    expect(find.text('发布到闲鱼（5 个）'), findsOneWidget);
    expect(find.textContaining('正式发布到闲鱼并上架'), findsWidgets);
    expect(lookup.lookupCalls, 0, reason: '本地识别成功时不得触发外部查找');

    await tester.tap(find.byKey(const Key('review-cta-btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('done-page')), findsOneWidget);
    expect(find.text('全部处理完毕'), findsOneWidget);
    expect(find.textContaining('已正式发布到闲鱼并上架'), findsOneWidget);
    expect(find.text('全部处理完毕，已在闲鱼上架'), findsOneWidget);
    expect(xianyu.createProductCalls, 5);
    expect(xianyu.publishCalls, 5);
    expect(xianyu.downShelfCalls, 0);
    expect(xianyu.detailCalls, 5);
    expect(host.uploadCalls, 19);
    expect(host.waitCalls, 19, reason: '创建商品前确认每张图片公网可用');
    expect(host.deleteCalls, 19, reason: '发品成功后清理 GitHub 图片');
    expect(controller.publishHadError, isFalse);
    expect(controller.tasks.first.statusText, '已全部上架到闲鱼');

    // 验证客户端构造的闲管家请求体字段
    final payload = xianyu.createPayloads.first;
    expect(payload['item_biz_type'], 2);
    expect(payload['sp_biz_type'], 24);
    expect(payload['channel_cat_id'], '4c49139fe1b6ae4aac899d2620c5df2b');
    expect((payload['channel_pv'] as List).length, 3);
    expect(payload['price'], 10000);
    expect(payload['original_price'], 10000);
    expect(payload['express_fee'], 0);
    expect(payload['stock'], 1);
    expect(payload['stuff_status'], 100);
    final shop = (payload['publish_shop'] as List).first as Map;
    expect(shop['service_support'], '');
    expect((shop['images'] as List).first.toString(), startsWith('https://'));
    expect((payload['book_data'] as Map)['isbn'], isNotEmpty);

    await tester.tap(find.byKey(const Key('done-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(find.text('5 个套装 · 19 张照片'), findsOneWidget);
    expect(find.textContaining('已全部上架到闲鱼'), findsOneWidget);
    expect(find.byType(Image), findsNothing, reason: '任务页不展示历史照片');
  });

  testWidgets('E2E-02 发布到闲鱼：正式上架，不自动下架', (tester) async {
    final xianyu = FakeXianyuApi();
    final host = FakeImageHost();
    final controller = await buildTestController(xianyu: xianyu, imageHost: host);
    await _pumpApp(tester, controller);

    await _runToReview(tester);
    expect(find.text('发布到闲鱼（5 个）'), findsOneWidget);
    expect(find.textContaining('通过闲管家接口逐个正式发布到闲鱼并上架'), findsOneWidget);

    await tester.tap(find.byKey(const Key('review-cta-btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('done-page')), findsOneWidget);
    expect(find.textContaining('已正式发布到闲鱼并上架'), findsOneWidget);
    expect(find.text('全部处理完毕，已在闲鱼上架'), findsOneWidget);
    expect(controller.publishRows.every((r) => r.stage == ListingStage.onSale), isTrue);
    expect(xianyu.createProductCalls, 5);
    expect(xianyu.publishCalls, 5);
    expect(xianyu.downShelfCalls, 0);
    expect(xianyu.detailCalls, 5);
    expect(host.uploadCalls, 19);
    expect(host.deleteCalls, 19);
    expect(controller.tasks.first.statusText, '已全部上架到闲鱼');
  });

  testWidgets('E2E-04 上架失败：完成页显示未全部完成与告警，任务记录失败', (tester) async {
    const on = SettingsModel(autoPublishToXianyu: true, defaultPriceCents: 10000, categoryName: '童书育儿');
    final xianyu = FakeXianyuApi()..publishStuck = true;
    final controller = await buildTestController(xianyu: xianyu, initialSettings: on);
    await _pumpApp(tester, controller);

    await _runToDone(tester);
    expect(find.byKey(const Key('done-page')), findsOneWidget);
    expect(find.text('处理未全部完成'), findsOneWidget);
    expect(find.textContaining('未能成功上架到闲鱼'), findsOneWidget);
    expect(controller.publishHadError, isTrue);
    expect(controller.tasks.first.success, isFalse);
    expect(controller.tasks.first.statusText, contains('部分失败'));
    expect(controller.publishRows.any((r) => r.stage == ListingStage.failed), isTrue);
    expect(xianyu.detailCalls, greaterThan(0));
  });

  testWidgets('E2E-03 本地 ISBN 失败才外部查找，且同组只查一次', (tester) async {
    final photos = [
      for (var i = 1; i <= 2; i++)
        PhotoItem(id: 'm$i', name: '神秘书_$i.png', path: '/tmp/神秘书_$i.png', bytes: kTinyPng),
    ];
    final lookup = FakeIsbnLookup(candidates: const [
      IsbnCandidate(isbn: '9787539472072', title: '神秘书', author: '作者', publisher: '出版社', confidence: 0.9),
    ]);
    final controller = await buildTestController(
      lookup: lookup,
      picker: FakePhotoPicker(photos),
      recognizer: FakeIsbnRecognizer({
        '神秘书_1.png': const IsbnRecognitionResult(ocrText: '神秘书 儿童绘本'),
        '神秘书_2.png': const IsbnRecognitionResult(ocrText: '神秘书 内页'),
      }),
    );
    await controller.openPicker();
    await controller.processSelected();

    expect(controller.sets.length, 1);
    expect(controller.sets.first.actualCount, 2);
    expect(controller.sets.first.isbn, '9787539472072');
    expect(controller.sets.first.isbnSource, 'EXTERNAL_LOOKUP');
    expect(controller.sets.first.isbnPending, isFalse);
    expect(lookup.lookupCalls, 1, reason: '同组只触发一次外部查找');
    expect(controller.sets.first.description, contains('系列共2本'));
  });

  testWidgets('Review 编辑弹窗：非法 ISBN 拦截，合法后保存成功', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);
    await _runToReview(tester);
    await tester.tap(find.byKey(const ValueKey('set-card-set-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('edit-isbn-field')), '123');
    await tester.tap(find.byKey(const Key('edit-save-btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ISBN 不是有效的 13 位 ISBN'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('edit-isbn-field')), '9787544812368');
    await tester.tap(find.byKey(const Key('edit-save-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-save-btn')), findsNothing);
    expect(controller.sets.first.isbn, '9787544812368');
  });

  testWidgets('确认套装页点击已处理图片可打开大图并切换处理前/处理后', (tester) async {
    final controller = await buildTestController(
      picker: FakePhotoPicker([
        PhotoItem(id: 'v1', name: 'IMG_v1.jpg', path: '/tmp/v1.png', bytes: kTinyPng),
      ]),
    );
    await _pumpApp(tester, controller);
    await _runToReview(tester);

    expect(find.textContaining('插图精美'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('set-preview-set-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photo-gallery')), findsOneWidget);
    expect(find.byKey(const Key('gallery-after-toggle')), findsOneWidget);
    await tester.tap(find.byKey(const Key('gallery-before-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photo-gallery')), findsOneWidget);
    await tester.tap(find.byKey(const Key('gallery-after-toggle')));
    await tester.pumpAndSettle();
    // 关闭大图
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photo-gallery')), findsNothing);
  });

  testWidgets('图库可手动编辑单张图片并从套装移除', (tester) async {
    final processor = FakeImageProcessor();
    final saver = FakeImageSaver();
    final picker = FakePhotoPicker([
      PhotoItem(id: 'v1', name: 'IMG_v1.jpg', path: '/tmp/v1.png', bytes: kTinyPng),
      PhotoItem(id: 'v2', name: 'IMG_v2.jpg', path: '/tmp/v2.png', bytes: kTinyPng),
    ]);
    final controller = await buildTestController(
      processor: processor,
      imageSaver: saver,
      picker: picker,
    );
    await _pumpApp(tester, controller);
    await _runToReview(tester);

    await tester.tap(find.byKey(const ValueKey('set-preview-set-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gallery-add-btn')), findsOneWidget);
    expect(find.byKey(const Key('gallery-edit-btn')), findsOneWidget);
    expect(find.byKey(const Key('gallery-save-all-btn')), findsOneWidget);
    expect(find.byKey(const Key('gallery-remove-btn')), findsOneWidget);
    final addY = tester.getCenter(find.byKey(const Key('gallery-add-btn'))).dy;
    expect(tester.getCenter(find.byKey(const Key('gallery-edit-btn'))).dy, closeTo(addY, 0.5));
    expect(tester.getCenter(find.byKey(const Key('gallery-save-all-btn'))).dy, closeTo(addY, 0.5));
    expect(tester.getCenter(find.byKey(const Key('gallery-remove-btn'))).dy, closeTo(addY, 0.5));

    picker.photos = [
      PhotoItem(id: 'v3', name: 'IMG_v3.jpg', path: '/tmp/v3.png', bytes: kTinyPng),
    ];
    await tester.tap(find.byKey(const Key('gallery-add-btn')));
    await tester.pumpAndSettle();
    expect(controller.sets.first.photos.length, 3);
    expect(controller.sets.first.photos.last.id, 'v3');
    expect(find.textContaining('已加入 1 张图片到套装'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('gallery-save-all-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-processed-option')));
    await tester.pumpAndSettle();
    expect(saver.filenames.length, 3);
    expect(find.textContaining('已保存 3 张处理后图片'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('gallery-save-all-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-original-option')));
    await tester.pumpAndSettle();
    expect(saver.filenames.length, 6);
    expect(saver.filenames.last, contains('原图_3'));
    expect(find.textContaining('已保存 3 张原图'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('gallery-edit-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photo-edit-page')), findsOneWidget);
    expect(find.byKey(const Key('photo-edit-remove-btn')), findsNothing);

    await tester.tap(find.byKey(const Key('photo-rotate-right-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo-crop-toggle-btn')));
    await tester.pumpAndSettle();
    final cropRect = tester.getRect(find.byKey(const Key('photo-crop-area')));
    await tester.dragFrom(
      Offset(cropRect.right - 1, cropRect.center.dy),
      Offset(-cropRect.width * 0.25, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo-edit-save-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photo-edit-page')), findsNothing);
    expect(controller.sets.first.photos.last.rotationDeg, 90);
    expect(processor.lastEditCrop![2], lessThan(0.95));

    expect(find.byKey(const Key('gallery-remove-btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('gallery-remove-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gallery-remove-confirm-btn')));
    await tester.pumpAndSettle();
    expect(controller.sets.first.photos.length, 2);

    await tester.tap(find.byKey(const Key('gallery-remove-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gallery-remove-confirm-btn')));
    await tester.pumpAndSettle();
    expect(controller.sets.first.photos.length, 1);

    await tester.tap(find.byKey(const Key('gallery-remove-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gallery-remove-confirm-btn')));
    await tester.pumpAndSettle();
    expect(controller.sets.first.photos.length, 1);
    expect(find.textContaining('至少保留'), findsOneWidget);
  });

  testWidgets('设置页可编辑闲管家与 GitHub 图床配置', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('AppKey'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AppKey'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('xianyu-shop-field')), findsNothing,
        reason: '店铺账号无需手填，保存 AppKey/AppSecret 后自动查询');
    await tester.enterText(find.byKey(const Key('xianyu-appkey-field')), 'app-key');
    await tester.enterText(find.byKey(const Key('xianyu-secret-field')), 'app-secret');
    await tester.tap(find.byKey(const Key('xianyu-save-btn')));
    await tester.pumpAndSettle();
    expect(controller.settings.xianyuAppKey, 'app-key');
    expect(controller.settings.isXianyuConfigured, isTrue);
    expect(controller.settings.xianyuShopUserName, 'xy_test_shop');
    expect(controller.settings.xianyuShopName, '小金子的小铺子');

    final githubRow = find.text('GitHub 仓库');
    await tester.ensureVisible(githubRow);
    await tester.pumpAndSettle();
    await tester.tap(githubRow);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('github-repo-field')), 'wolfjin/xianyu-book-images');
    await tester.enterText(find.byKey(const Key('github-token-field')), 'ghp_test');
    await tester.tap(find.byKey(const Key('github-save-btn')));
    await tester.pumpAndSettle();
    expect(controller.settings.githubToken, 'ghp_test');
    expect(controller.settings.isImageHostConfigured, isTrue);
  });

  testWidgets('处理过程可取消：点击取消后返回且不生成套装', (tester) async {
    final slow = _SlowProcessor();
    final controller = await buildTestController(
      processor: slow,
      picker: FakePhotoPicker([PhotoItem(id: 'c1', name: '儿童五步学画_1.png', path: '/tmp/c.png', bytes: kTinyPng)]),
    );
    await _pumpApp(tester, controller);
    await tester.tap(find.byKey(const Key('home-select-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('start-process-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('processing-page')), findsOneWidget);
    expect(find.byKey(const Key('processing-cancel-btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('processing-cancel-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('processing-page')), findsNothing);
    slow.complete();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.isProcessing, isFalse);
    expect(controller.sets, isEmpty);
  });

  testWidgets('设置页可测试三块连通性，并移除无用说明', (tester) async {
    final xianyu = FakeXianyuApi();
    final host = FakeImageHost();
    final ai = FakeAiConnectionTester();
    const settings = SettingsModel(
      autoPublishToXianyu: false,
      defaultPriceCents: 10000,
      categoryName: '童书育儿',
      xianyuAppKey: 'app-key',
      xianyuAppSecret: 'app-secret',
      githubToken: 'ghp_test',
      githubRepo: 'wolfjin/xianyu-book-images',
      githubBranch: 'main',
      aiBaseUrl: 'https://api.deepseek.com/v1',
      aiApiKey: 'sk-test',
      aiModel: 'deepseek-chat',
    );
    final controller = await buildTestController(
      xianyu: xianyu,
      imageHost: host,
      aiConnectionTester: ai,
      initialSettings: settings,
    );
    await _pumpApp(tester, controller);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    expect(find.textContaining('无需手填'), findsNothing);
    expect(find.textContaining('保存 AppKey/AppSecret 后自动向闲管家查询'), findsNothing);
    expect(find.textContaining('Contents: Read and write'), findsNothing);
    expect(find.textContaining('chat/completions'), findsNothing);
    expect(find.textContaining('例如 https://api.deepseek.com/v1'), findsNothing);
    expect(find.text('图片处理'), findsNothing);
    expect(find.text('裁剪留白'), findsNothing);
    expect(find.text('提亮 Gamma'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('test-xianyu-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-xianyu-btn')));
    await tester.pumpAndSettle();
    expect(controller.xianyuTest.ok, isTrue);
    expect(find.textContaining('连接成功：小金子的小铺子'), findsWidgets);
    expect(controller.settings.xianyuShopName, '小金子的小铺子');

    await tester.ensureVisible(find.byKey(const Key('test-github-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-github-btn')));
    await tester.pumpAndSettle();
    expect(host.testCalls, 1);
    expect(controller.githubTest.ok, isTrue);
    expect(find.textContaining('连接成功：wolfjin/xianyu-book-images@main'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('test-ai-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-ai-btn')));
    await tester.pumpAndSettle();
    expect(ai.calls, 1);
    expect(controller.aiTest.ok, isTrue);
    expect(find.textContaining('连接成功：deepseek-chat'), findsOneWidget);

    xianyu.failListShops = true;
    host.failTest = true;
    ai.fail = true;
    await tester.ensureVisible(find.byKey(const Key('test-xianyu-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-xianyu-btn')));
    await tester.pumpAndSettle();
    expect(controller.xianyuTest.ok, isFalse);
    expect(find.textContaining('mock xianyu auth failed'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('test-github-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-github-btn')));
    await tester.pumpAndSettle();
    expect(controller.githubTest.ok, isFalse);
    expect(find.textContaining('mock github auth failed'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('test-ai-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-ai-btn')));
    await tester.pumpAndSettle();
    expect(controller.aiTest.ok, isFalse);
    expect(find.textContaining('mock ai failed'), findsOneWidget);
  });

  testWidgets('确认页去掉手动 AI/旋转入口；保存任务后可从任务页恢复继续编辑', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);
    await _runToReview(tester);

    expect(find.byKey(const Key('ai-group-btn')), findsNothing);
    expect(find.byKey(const Key('ai-optimize-all-btn')), findsNothing);
    expect(find.byKey(const Key('review-save-task-btn')), findsOneWidget);
    expect(controller.tasks.length, 1, reason: '处理完成自动保存草稿任务');

    await tester.tap(find.byKey(const ValueKey('set-card-set-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('review-edit-page')), findsOneWidget);
    expect(find.byKey(const Key('edit-rotate-btn')), findsNothing);
    expect(find.byKey(const Key('edit-ai-btn')), findsNothing);
    await tester.tap(find.byKey(const Key('edit-back-btn')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('review-save-task-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('review-save-task-btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('任务已保存'), findsOneWidget);

    await tester.tap(find.byKey(const Key('review-back-btn')));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(find.text('5 个套装 · 19 张照片'), findsOneWidget);
    expect(find.textContaining('已保存 · 可继续编辑发布'), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    final task = controller.tasks.first;
    await tester.tap(find.byKey(ValueKey('task-card-${task.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('review-page')), findsOneWidget);
    expect(find.byKey(const Key('review-set-count')), findsOneWidget);
    expect(controller.sets.length, 5);
    expect(controller.sets.first.photos, isNotEmpty);
  });

  testWidgets('确认页可全选/取消全选/单独勾选套装并只发布选中套装', (tester) async {
    final xianyu = FakeXianyuApi();
    final host = FakeImageHost();
    final controller = await buildTestController(xianyu: xianyu, imageHost: host);
    await _pumpApp(tester, controller);
    await _runToReview(tester);

    expect(controller.selectedSetCount, 5);
    expect(find.text('发布到闲鱼（5 个）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('select-all-sets-btn')));
    await tester.pump();
    expect(controller.selectedSetCount, 0);
    await tester.tap(find.byKey(const Key('select-all-sets-btn')));
    await tester.pump();
    expect(controller.selectedSetCount, 5);

    for (final id in ['set-2', 'set-3', 'set-4', 'set-5']) {
      await tester.ensureVisible(find.byKey(ValueKey('set-select-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('set-select-$id')));
      await tester.pump();
    }
    expect(controller.selectedSetCount, 1);
    expect(find.text('发布到闲鱼（1 个）'), findsOneWidget);

    await tester.tap(find.byKey(const Key('review-cta-btn')));
    await tester.pumpAndSettle();
    expect(xianyu.createProductCalls, 1);
    expect(xianyu.publishCalls, 1);
    expect(host.uploadCalls, 1);
    expect(host.deleteCalls, 1);
    expect(controller.tasks.first.succeededSetIds, ['set-1']);
    expect(controller.tasks.first.statusText, '已全部上架到闲鱼');
  });

  testWidgets('任务页可以删除任务', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);
    await _runToReview(tester);
    tester.state<NavigatorState>(find.byType(Navigator)).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(controller.tasks.length, 1);
    final id = controller.tasks.first.id;
    await tester.tap(find.byKey(ValueKey('task-delete-$id')));
    await tester.pumpAndSettle();
    expect(find.text('删除任务'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-delete-confirm-btn')));
    await tester.pumpAndSettle();
    expect(controller.tasks, isEmpty);
    expect(find.text('还没有处理记录'), findsOneWidget);
  });

  testWidgets('任务页空状态与设置开关默认关闭', (tester) async {
    final controller = await buildTestController();
    await _pumpApp(tester, controller);
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(find.text('还没有处理记录'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}

class _SlowProcessor implements ImageProcessor {
  final Completer<ProcessedImage> _completer = Completer<ProcessedImage>();

  void complete() {
    if (!_completer.isCompleted) {
      _completer.complete(ProcessedImage(bytes: kTinyPng, width: 100, height: 140, rotationDeg: 0, gamma: 1.03));
    }
  }

  @override
  Future<ProcessedImage> process(Uint8List bytes, {int? forcedRotationDeg}) => _completer.future;
}
