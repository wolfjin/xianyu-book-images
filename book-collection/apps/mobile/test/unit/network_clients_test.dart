import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:book_collection/core/domain/models.dart';
import 'package:book_collection/core/network/ai_connection.dart';
import 'package:book_collection/core/network/ai_description.dart';
import 'package:book_collection/core/network/ai_grouping.dart';
import 'package:book_collection/core/network/api_exception.dart';
import 'package:book_collection/core/network/image_host.dart';
import 'package:book_collection/core/network/ai_count.dart';
import 'package:book_collection/core/network/isbn_lookup.dart';
import 'package:book_collection/core/domain/description_policy.dart';
import 'package:book_collection/core/network/xianyu_client.dart';
import 'package:book_collection/core/network/vision_planner.dart';
import 'package:book_collection/core/network/ai_set_info.dart';
import 'package:book_collection/core/imaging/vision_prep.dart';
import '../helpers/test_app.dart' show kTinyPng;

http.Response _jsonResponse(Object body, int status) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

BookSetCandidate _sampleSet() => BookSetCandidate(
      id: 's1',
      title: '儿童五步学画',
      isbn: '9787539472072',
      actualCount: 2,
      author: '王翠',
      publisher: '湖北美术出版社',
      description: '儿童五步学画系列共2本，湖北美术出版社正版，王翠经典作品，适合3-9岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter',
      photos: const [],
    );

void main() {
  group('闲管家客户端签名与请求', () {
    test('buildSign matches known MD5 vector', () {
      expect(XianyuDirectClient.md5Hex('{"a":1}'), 'bb6cb5c68df4652941caf652a366f2d8');
      expect(
        XianyuDirectClient.buildSign('app-test', 'secret-test', '{"a":1}', '1700000000'),
        '41b33fd9c5a96398f7c92f74f9dbaaad',
      );
    });

    test('buildXianyuCreatePayload fills validated fields', () {
      final payload = buildXianyuCreatePayload(
        set: _sampleSet(),
        imageUrls: ['https://cdn.example.com/a.jpg'],
        shopUserName: 'xy_test_shop',
      );
      expect(payload['item_biz_type'], 2);
      expect(payload['sp_biz_type'], 24);
      expect(payload['channel_cat_id'], '4c49139fe1b6ae4aac899d2620c5df2b');
      expect((payload['channel_pv'] as List).length, 3);
      expect(payload['price'], 10000);
      expect(payload['original_price'], 10000);
      expect(payload['express_fee'], 0);
      expect(payload['stock'], 1);
      expect(payload['stuff_status'], 100);
      expect(payload.containsKey('publish_status'), isFalse);
      final shop = (payload['publish_shop'] as List).first as Map;
      expect(shop['service_support'], '');
      expect(shop['images'], ['https://cdn.example.com/a.jpg']);
      expect(shop['user_name'], 'xy_test_shop');
      expect((payload['book_data'] as Map)['isbn'], '9787539472072');
    });

    test('buildXianyuCreatePayload content 去掉描述开头单独一行的标题', () {
      final base = _sampleSet();
      final set = base.copyWith(
        title: '小屁孩日记',
        description: '小屁孩日记\n小屁孩日记系列共2本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter',
      );
      final payload = buildXianyuCreatePayload(
        set: set,
        imageUrls: ['https://cdn.example.com/a.jpg'],
        shopUserName: 'xy_test_shop',
      );
      final shop = (payload['publish_shop'] as List).first as Map;
      expect(shop['title'], '小屁孩日记');
      expect((shop['content'] as String).startsWith('小屁孩日记系列共2本'), isTrue);
      expect((shop['content'] as String).contains('小屁孩日记\n'), isFalse);
    });

    test('XianyuDirectClient signs request, parses create/detail and error', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/product/create')) {
          return _jsonResponse({'code': 0, 'msg': 'ok', 'data': {'product_id': 'P-1'}}, 200);
        }
        if (request.url.path.endsWith('/product/detail')) {
          return _jsonResponse({
            'code': 0,
            'msg': 'ok',
            'data': {
              'product_status': 22,
              'publish_status': 3,
              'publish_shop': [
                {'item_id': 'item-1'}
              ],
            },
          }, 200);
        }
        if (request.url.path.endsWith('/product/downShelf')) {
          return _jsonResponse({'code': 5001, 'msg': 'mock bad request'}, 200);
        }
        return _jsonResponse({'code': 0, 'msg': 'ok', 'data': {}}, 200);
      });
      final api = XianyuDirectClient(
        config: const XianyuConfig(appKey: 'app-test', appSecret: 'secret-test', shopUserName: 'xy_test_shop'),
        client: client,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final payload = buildXianyuCreatePayload(set: _sampleSet(), imageUrls: ['https://x/a.jpg'], shopUserName: 'xy_test_shop');
      final id = await api.createProduct(payload);
      expect(id, 'P-1');
      final req = requests.first;
      expect(req.url.queryParameters['appid'], 'app-test');
      expect(req.url.queryParameters['timestamp'], '1700000000');
      expect(req.url.queryParameters['sign'], XianyuDirectClient.buildSign('app-test', 'secret-test', jsonEncode(payload), '1700000000'));
      expect(req.headers['Content-Type'], startsWith('application/json'));

      final detail = await api.getProductDetail('P-1');
      expect(detail.productStatus, 22);
      expect(detail.publishStatus, 3);
      expect(detail.itemId, 'item-1');

      await expectLater(
        api.downShelfProduct('P-1'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'GOOFISH_ERROR')),
      );
    });

    test('XianyuDirectClient 请求 product_id 时传数字类型', () async {
      final bodies = <String, Map<String, dynamic>>{};
      final client = MockClient((request) async {
        final path = request.url.path.split('/').last;
        bodies[path] = jsonDecode(request.body) as Map<String, dynamic>;
        if (path == 'detail') {
          return _jsonResponse({'code': 0, 'msg': 'ok', 'data': {'product_status': 22}}, 200);
        }
        return _jsonResponse({'code': 0, 'msg': 'ok', 'data': {}}, 200);
      });
      final api = XianyuDirectClient(
        config: const XianyuConfig(appKey: 'app-test', appSecret: 'secret-test', shopUserName: 'shop'),
        client: client,
      );
      await api.publishProduct('1890577888249157', ['shop']);
      await api.getProductDetail('1890577888249157');
      await api.downShelfProduct('1890577888249157');
      expect(bodies['publish']!['product_id'], 1890577888249157);
      expect(bodies['detail']!['product_id'], 1890577888249157);
      expect(bodies['downShelf']!['product_id'], 1890577888249157);
      expect(bodies['publish']!['user_name'], ['shop']);
    });

    test('XianyuDirectClient rejects missing credentials', () async {
      final api = XianyuDirectClient(
        config: const XianyuConfig(appKey: '', appSecret: '', shopUserName: ''),
        client: MockClient((_) async => _jsonResponse({}, 200)),
      );
      await expectLater(
        api.createProduct({}),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NOT_CONFIGURED')),
      );
    });
  });

  group('AI 套装信息与描述', () {
    test('OpenAiCompatibleSetInfoEnricher 解析标题/作者/出版社/适龄/ISBN/描述', () async {
      final requests = <http.Request>[];
      final desc = '小兔彼得和他的朋友们系列共4本，安徽教育出版社正版，毕翠克丝·波特经典童话，适合3-9岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter';
      var call = 0;
      final client = MockClient((request) async {
        requests.add(request);
        call += 1;
        if (call == 1) {
          return _jsonResponse({
            'choices': [
              {
                'message': {'content': '{"bookCount":4,"confidence":0.95,"reason":"整体照可见4本"}'}
              }
            ]
          }, 200);
        }
        final payload = jsonEncode({
          'title': '小兔彼得和他的朋友们（全3册）',
          'author': '毕翠克丝·波特',
          'publisher': '安徽教育出版社',
          'isbn': '9787539472072',
          'ageMin': 3,
          'ageMax': 9,
          'description': desc,
        });
        return _jsonResponse({
          'choices': [
            {
              'message': {'content': '```json\n$payload\n```'}
            }
          ]
        }, 200);
      });
      final enricher = OpenAiCompatibleSetInfoEnricher(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-test',
        model: 'deepseek-flash',
        client: client,
      );
      final set = BookSetCandidate(
        id: 'set-1',
        title: '待确认',
        isbn: '',
        actualCount: 3,
        author: '',
        publisher: '',
        description: '',
        photos: [PhotoItem(id: 'p1', name: 'IMG_1.jpg', path: '/tmp/1.png', bytes: Uint8List.fromList(kTinyPng))],
      );
      final r = await enricher.enrich(
        set: set,
        ocrText: '小兔彼得 毕翠克丝',
        photos: [VisionImageInput(bytes: Uint8List.fromList(kTinyPng))],
      );
      expect(r.title, '小兔彼得和他的朋友们');
      expect(r.author, '毕翠克丝·波特');
      expect(r.publisher, '安徽教育出版社');
      expect(r.isbn, '9787539472072');
      expect(r.ageRange, '3-9');
      expect(r.bookCount, 4);
      expect(r.description, contains('适合3-9岁小朋友阅读'));
      expect(requests.length, 2);
      expect(requests.first.body, contains('reasoning_effort'));
      expect(requests.first.body, contains('data:image/jpeg;base64,'));
      expect(requests.first.body, contains('bookCount'));
    });
  });

  group('图片公网预热', () {
    test('GitHubImageHost.waitUntilAvailable 遇到镜像不可用会切换可用镜像', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'jsd.onmicrosoft.cn') {
          return http.Response('not found', 404, headers: {'content-type': 'text/plain'});
        }
        return http.Response.bytes([1, 2, 3], 200, headers: {'content-type': 'image/jpeg'});
      });
      final host = GitHubImageHost(
        token: 't',
        repo: 'a/b',
        client: client,
        waitRetryDelay: Duration.zero,
        waitMaxAttempts: 4,
      );
      final resolved = await host.waitUntilAvailable('https://cdn.jsdelivr.net/gh/a/b@sha/tasks/1.jpg');
      expect(resolved, contains('fastly.jsdelivr.net'));
      expect(hosts, containsAll(['jsd.onmicrosoft.cn', 'fastly.jsdelivr.net']));
    });

    test('GitHubImageHost.waitUntilAvailable 所有镜像重试耗尽后抛错', () async {
      var gets = 0;
      final client = MockClient((request) async {
        gets += 1;
        return http.Response('not found', 404, headers: {'content-type': 'text/plain'});
      });
      final host = GitHubImageHost(
        token: 't',
        repo: 'a/b',
        client: client,
        waitRetryDelay: Duration.zero,
        waitMaxAttempts: 1,
      );
      await expectLater(
        host.waitUntilAvailable('https://cdn.jsdelivr.net/gh/a/b@sha/tasks/1.jpg'),
        throwsA(isA<ApiException>()),
      );
      expect(gets, greaterThanOrEqualTo(6));
    });
  });

  group('视觉大模型规划', () {
    test('OpenAiCompatibleVisionPlanner 解析旋转/裁剪、校验方向并分组', () async {
      final requests = <http.Request>[];
      var call = 0;
      final client = MockClient((request) async {
        requests.add(request);
        call += 1;
        if (call == 1) {
          return _jsonResponse({
            'choices': [
              {
                'message': {
                  'content': '```json\n{"rotation":90,"crop":[100,200,900,800],"confidence":0.95}\n```'
                }
              }
            ]
          }, 200);
        }
        if (call == 2) {
          return _jsonResponse({
            'choices': [
              {
                'message': {'content': '{"correction":180}'}
              }
            ]
          }, 200);
        }
        return _jsonResponse({
          'choices': [
            {
              'message': {'content': '{"sets":[[1,2],[3,4]]}'}
            }
          ]
        }, 200);
      });
      final planner = OpenAiCompatibleVisionPlanner(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-test',
        model: 'deepseek-flash',
        client: client,
      );
      final tiny = Uint8List.fromList(kTinyPng);
      final plan = await planner.planPhoto(tiny);
      expect(plan.rotationDeg, 90);
      expect(plan.crop.left, closeTo(0.1, 0.001));
      expect(plan.crop.top, closeTo(0.2, 0.001));
      expect(plan.crop.right, closeTo(0.9, 0.001));
      expect(plan.crop.bottom, closeTo(0.8, 0.001));
      expect(requests[0].body, contains('reasoning_effort'));
      expect(requests[0].body, contains('data:image/jpeg;base64,'));

      final correction = await planner.verifyUpright(tiny);
      expect(correction, 180);

      final groups = await planner.groupPhotos([
        VisionImageInput(bytes: tiny),
        VisionImageInput(bytes: tiny),
        VisionImageInput(bytes: tiny),
        VisionImageInput(bytes: tiny),
      ]);
      expect(groups, [
        [0, 1],
        [2, 3],
      ]);
    });

    test('OpenAiCompatibleVisionPlanner 拒绝非法裁剪框', () async {
      final client = MockClient((_) async => _jsonResponse({
            'choices': [
              {
                'message': {'content': '{"rotation":45,"crop":[100,100,110,110]}'}
              }
            ]
          }, 200));
      final planner = OpenAiCompatibleVisionPlanner(
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'vision-model',
        client: client,
      );
      await expectLater(
        planner.planPhoto(Uint8List.fromList(kTinyPng)),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('GitHub 图床客户端', () {
    test('uploads via GitHub contents API and returns jsDelivr URL', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _jsonResponse({
          'content': {'path': 'tasks/x.jpg'},
          'commit': {'sha': 'abc123'},
        }, 201);
      });
      final host = GitHubImageHost(
        token: 'ghp_test',
        repo: 'wolfjin/xianyu-book-images',
        branch: 'main',
        client: client,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final url = await host.upload(bytes: Uint8List.fromList([1, 2, 3]), filename: 'cover 1.jpg');
      expect(url, startsWith('https://cdn.jsdelivr.net/gh/wolfjin/xianyu-book-images@abc123/tasks/'));
      expect(url, endsWith('.jpg'));
      expect(captured.method, 'PUT');
      expect(captured.url.host, 'api.github.com');
      expect(captured.url.path, startsWith('/repos/wolfjin/xianyu-book-images/contents/tasks/'));
      expect(captured.headers['Authorization'], 'Bearer ghp_test');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['branch'], 'main');
      expect(body['content'], base64Encode([1, 2, 3]));
      expect(body['message'], isNotEmpty);
    });

    test('上传遇到网络中断会自动重试并成功', () async {
      var puts = 0;
      final client = MockClient((request) async {
        if (request.method == 'PUT') {
          puts += 1;
          if (puts < 3) throw http.ClientException('Software caused connection abort');
          return _jsonResponse({
            'content': {'path': 'tasks/x.jpg', 'sha': 'blob-sha'},
            'commit': {'sha': 'abc123'},
          }, 201);
        }
        return _jsonResponse({}, 200);
      });
      final host = GitHubImageHost(
        token: 'ghp_test',
        repo: 'wolfjin/xianyu-book-images',
        client: client,
        uploadRetryDelay: Duration.zero,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final url = await host.upload(bytes: Uint8List.fromList([1, 2, 3]), filename: 'piece.jpg');
      expect(puts, 3);
      expect(url, startsWith('https://cdn.jsdelivr.net/gh/wolfjin/xianyu-book-images@abc123/tasks/'));
    });

    test('上传重试遇到文件已存在（422）时复用已上传文件', () async {
      var puts = 0;
      var gets = 0;
      final client = MockClient((request) async {
        if (request.method == 'PUT') {
          puts += 1;
          return _jsonResponse({'message': '"sha" wasn\'t supplied.'}, 422);
        }
        if (request.method == 'GET') {
          gets += 1;
          return _jsonResponse({'sha': 'blob-sha'}, 200);
        }
        return _jsonResponse({}, 200);
      });
      final host = GitHubImageHost(
        token: 'ghp_test',
        repo: 'wolfjin/xianyu-book-images',
        branch: 'main',
        client: client,
        uploadRetryDelay: Duration.zero,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final url = await host.upload(bytes: Uint8List.fromList([1, 2, 3]), filename: 'piece.jpg');
      expect(puts, 1);
      expect(gets, 1);
      expect(url, startsWith('https://cdn.jsdelivr.net/gh/wolfjin/xianyu-book-images@main/tasks/'));
    });

    test('deleteByUrl deletes uploaded file with cached blob sha', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'PUT') {
          return _jsonResponse({
            'content': {'path': 'tasks/x.jpg', 'sha': 'blob-sha'},
            'commit': {'sha': 'abc123'},
          }, 201);
        }
        if (request.method == 'DELETE') {
          return http.Response('', 200);
        }
        return _jsonResponse({}, 200);
      });
      final host = GitHubImageHost(
        token: 'ghp_test',
        repo: 'wolfjin/xianyu-book-images',
        branch: 'main',
        client: client,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final url = await host.upload(bytes: Uint8List.fromList([1, 2, 3]), filename: 'cover 1.jpg');
      await host.deleteByUrl(url);
      expect(requests.length, 2);
      final del = requests.last;
      expect(del.method, 'DELETE');
      expect(del.url.path, startsWith('/repos/wolfjin/xianyu-book-images/contents/tasks/'));
      final body = jsonDecode(del.body) as Map<String, dynamic>;
      expect(body['sha'], 'blob-sha');
      expect(body['branch'], 'main');
    });

    test('rejects missing config and GitHub errors', () async {
      final missing = GitHubImageHost(token: '', repo: '', client: MockClient((_) async => _jsonResponse({}, 200)));
      await expectLater(
        missing.upload(bytes: Uint8List.fromList([1]), filename: 'a.jpg'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NOT_CONFIGURED')),
      );
      final failing = GitHubImageHost(
        token: 't',
        repo: 'a/b',
        client: MockClient((_) async => _jsonResponse({'message': 'Bad credentials'}, 401)),
      );
      await expectLater(
        failing.upload(bytes: Uint8List.fromList([1]), filename: 'a.jpg'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'IMAGE_HOST_ERROR')),
      );
    });
  });

  group('AI 描述优化客户端', () {
    test('calls OpenAI compatible chat/completions and validates result', () async {
      late http.Request captured;
      final validDesc = '我的环球旅行手册系列共8本，中文正版，经典儿童读物，适合3-9岁小朋友阅读。\n$descriptionBodyTemplate\n\n$shippingFooter';
      final client = MockClient((request) async {
        captured = request;
        return _jsonResponse({
          'choices': [
            {
              'message': {'content': validDesc}
            }
          ]
        }, 200);
      });
      final opt = OpenAiCompatibleDescriptionOptimizer(
        baseUrl: 'https://api.example.com/v1/',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
        client: client,
      );
      final set = _sampleSet().copyWith(actualCount: 8);
      final out = await opt.optimize(set: set, ocrText: '环球旅行手册');
      expect(out, contains('系列共8本'));
      expect(captured.url.toString(), 'https://api.example.com/v1/chat/completions');
      expect(captured.headers['Authorization'], 'Bearer sk-test');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['model'], 'deepseek-chat');
      expect((body['messages'] as List).length, 2);
    });

    test('rejects invalid AI output and missing config', () async {
      final badClient = MockClient((request) async => _jsonResponse({
            'choices': [
              {
                'message': {'content': '【书名】我的环球旅行手册\n内容太短'}
              }
            ]
          }, 200));
      final opt = OpenAiCompatibleDescriptionOptimizer(
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk-test',
        model: 'm',
        client: badClient,
      );
      await expectLater(
        opt.optimize(set: _sampleSet(), ocrText: ''),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'DESCRIPTION_INVALID')),
      );
      final missing = OpenAiCompatibleDescriptionOptimizer(baseUrl: '', apiKey: '', model: '', client: badClient);
      await expectLater(
        missing.optimize(set: _sampleSet(), ocrText: ''),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NOT_CONFIGURED')),
      );
    });
  });

  group('AI 分组客户端', () {
    test('parses sets JSON and rejects incomplete coverage', () async {
      final client = MockClient((request) async => _jsonResponse({
            'choices': [
              {
                'message': {'content': '```json\n{"sets": [[0, 1, 2], [3, 4, 5]]}\n```'}
              }
            ]
          }, 200));
      final opt = OpenAiCompatibleGroupingOptimizer(
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk-test',
        model: 'qwen-vl-max',
        client: client,
      );
      final infos = [
        for (var i = 0; i < 6; i++)
          GroupingPhotoInfo(index: i, name: 'IMG_$i.jpg', isbn: '', multiBookHint: i == 0 || i == 3, ocrText: 'ocr$i'),
      ];
      final sets = await opt.group(infos);
      expect(sets, [
        [0, 1, 2],
        [3, 4, 5]
      ]);

      final badClient = MockClient((request) async => _jsonResponse({
            'choices': [
              {
                'message': {'content': '{"sets": [[0, 1]]}'}
              }
            ]
          }, 200));
      final bad = OpenAiCompatibleGroupingOptimizer(
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk-test',
        model: 'm',
        client: badClient,
      );
      await expectLater(
        bad.group(infos),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'AI_ERROR')),
      );
    });
  });

  group('设置页连通性测试客户端', () {
    test('GitHub testConnection 校验仓库权限和分支', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/repos/a/b') {
          return _jsonResponse({'permissions': {'push': true}}, 200);
        }
        if (request.url.path == '/repos/a/b/branches/main') {
          return _jsonResponse({'name': 'main'}, 200);
        }
        return _jsonResponse({'message': 'Not Found'}, 404);
      });
      final host = GitHubImageHost(token: 'ghp_test', repo: 'a/b', branch: 'main', client: client);
      await host.testConnection();
      expect(requests.length, 2);
      expect(requests.first.headers['Authorization'], 'Bearer ghp_test');

      final noPush = GitHubImageHost(
        token: 'ghp_test',
        repo: 'a/b',
        branch: 'main',
        client: MockClient((_) async => _jsonResponse({'permissions': {'push': false}}, 200)),
      );
      await expectLater(
        noPush.testConnection(),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('写入权限'))),
      );

      final badToken = GitHubImageHost(
        token: 'bad',
        repo: 'a/b',
        branch: 'main',
        client: MockClient((_) async => _jsonResponse({'message': 'Bad credentials'}, 401)),
      );
      await expectLater(
        badToken.testConnection(),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('Token'))),
      );

      final missingBranch = GitHubImageHost(
        token: 't',
        repo: 'a/b',
        branch: 'nope',
        client: MockClient((request) async {
          if (request.url.path == '/repos/a/b') {
            return _jsonResponse({'permissions': {'push': true}}, 200);
          }
          return _jsonResponse({'message': 'Branch not found'}, 404);
        }),
      );
      await expectLater(
        missingBranch.testConnection(),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('分支'))),
      );
    });

    test('OpenAiCompatibleAiConnectionTester 发送最小请求并识别错误', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _jsonResponse({
          'choices': [
            {
              'message': {'content': 'pong'}
            }
          ]
        }, 200);
      });
      final tester = OpenAiCompatibleAiConnectionTester(client: client);
      await tester.testConnection(baseUrl: 'https://api.deepseek.com/v1/', apiKey: 'sk-test', model: 'deepseek-chat');
      expect(captured.url.toString(), 'https://api.deepseek.com/v1/chat/completions');
      expect(captured.headers['Authorization'], 'Bearer sk-test');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['model'], 'deepseek-chat');
      expect(body['max_tokens'], 1);

      final failing = OpenAiCompatibleAiConnectionTester(
        client: MockClient((_) async => _jsonResponse({
          'error': {'message': 'invalid key'}
        }, 401)),
      );
      await expectLater(
        failing.testConnection(baseUrl: 'https://api.deepseek.com/v1', apiKey: 'bad', model: 'm'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('invalid key'))),
      );
      final missing = OpenAiCompatibleAiConnectionTester(client: client);
      await expectLater(
        missing.testConnection(baseUrl: '', apiKey: '', model: ''),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NOT_CONFIGURED')),
      );
    });
  });

  group('大模型查 ISBN 客户端', () {
    test('解析大模型返回的 ISBN 与元数据', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _jsonResponse({
          'choices': [
            {
              'message': {
                'content': '```json\n{"title":"儿童五步学画","author":"王翠","publisher":"湖北美术出版社","isbn":"978-7-5394-7207-2"}\n```'
              }
            }
          ]
        }, 200);
      });
      final lookup = OpenAiCompatibleIsbnLookup(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
        client: client,
      );
      final result = await lookup.lookup(ocrText: '儿童五步学画 王翠', title: '套装 1');
      expect(result.length, 1);
      expect(result.single.isbn, '9787539472072');
      expect(result.single.title, '儿童五步学画');
      expect(result.single.author, '王翠');
      expect(result.single.publisher, '湖北美术出版社');
      expect(captured.url.toString(), 'https://api.deepseek.com/v1/chat/completions');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['model'], 'deepseek-chat');
    });

    test('非法 ISBN 返回空，接口错误抛出 ApiException', () async {
      final invalid = OpenAiCompatibleIsbnLookup(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk',
        model: 'm',
        client: MockClient((_) async => _jsonResponse({
              'choices': [
                {
                  'message': {'content': '{"isbn":"1234567890123"}'}
                }
              ]
            }, 200)),
      );
      expect(await invalid.lookup(ocrText: '测试书', title: '测试'), isEmpty);

      final failing = OpenAiCompatibleIsbnLookup(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk',
        model: 'm',
        client: MockClient((_) async => _jsonResponse({'message': 'boom'}, 500)),
      );
      await expectLater(
        failing.lookup(ocrText: '测试书', title: '测试'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'AI_ERROR')),
      );
    });
  });

  group('大模型册数识别客户端', () {
    test('解析大模型返回的册数并识别错误', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _jsonResponse({
          'choices': [
            {
              'message': {'content': '{"count": 9}'}
            }
          ]
        }, 200);
      });
      final estimator = OpenAiCompatibleBookCountEstimator(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
        client: client,
      );
      final count = await estimator.estimate(
        photoOcrTexts: const ['一堆书封面...', '单本封面'],
        fallbackPhotoCount: 5,
      );
      expect(count, 9);
      expect(captured.url.toString(), 'https://api.deepseek.com/v1/chat/completions');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['model'], 'deepseek-chat');

      final invalid = OpenAiCompatibleBookCountEstimator(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk',
        model: 'm',
        client: MockClient((_) async => _jsonResponse({
              'choices': [
                {
                  'message': {'content': '无法判断'}
                }
              ]
            }, 200)),
      );
      expect(await invalid.estimate(photoOcrTexts: const ['文字'], fallbackPhotoCount: 2), isNull);
    });
  });

  group('中文图书 ISBN 数据源', () {
    test('豆瓣建议 + 书目页解析 ISBN/作者/出版社', () async {
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add('${request.url.host}${request.url.path}');
        if (request.url.host == 'book.douban.com' && request.url.path == '/j/subject_suggest') {
          return _jsonResponse([
            {
              'url': 'https://book.douban.com/subject/4097264/',
              'title': '小兔彼得和他的朋友们（全3册）',
              'year': '2009',
              'author_name': '[英国] 比阿特丽克斯·波特',
              'id': '4097264',
              'type': 'b',
            }
          ], 200);
        }
        if (request.url.host == 'book.douban.com' && request.url.path == '/subject/4097264/') {
          return _jsonResponse({}, 200);
        }
        return _jsonResponse({'message': 'not found'}, 404);
      });
      // 书目页是 HTML，这里用单独的 client 返回 HTML
      final htmlClient = MockClient((request) async {
        paths.add('${request.url.host}${request.url.path}');
        if (request.url.path == '/j/subject_suggest') {
          return _jsonResponse([
            {
              'url': 'https://book.douban.com/subject/4097264/',
              'title': '小兔彼得和他的朋友们（全3册）',
              'year': '2009',
              'author_name': '毕翠克丝·波特',
              'id': '4097264',
              'type': 'b',
            }
          ], 200);
        }
        if (request.url.path == '/subject/4097264/') {
          return http.Response(
            '<html><body><h1>小兔彼得和他的朋友们（全3册）</h1>'
            '<div>作者: 毕翠克丝·波特</div><div>出版社: 安徽教育出版社</div>'
            '<div>ISBN: 978-7-5336-5359-0</div></body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });
      final lookup = PublicIsbnLookup(client: htmlClient);
      final result = await lookup.lookup(title: '小兔彼得和他的朋友们');
      expect(result, isNotEmpty);
      expect(result.first.isbn, '9787533653590');
      expect(result.first.title, contains('小兔彼得和他的朋友们'));
      expect(result.first.publisher, contains('安徽教育出版社'));
      expect(paths.any((p) => p.contains('subject_suggest')), isTrue);
      expect(paths.any((p) => p.contains('subject/4097264')), isTrue);

      // 便于确认 404 的 Douban 不会抛出阻断
      final emptyLookup = PublicIsbnLookup(client: client);
      expect(await emptyLookup.lookup(title: '小兔彼得和他的朋友们'), isEmpty);
    });

    test('360 搜索从摘要中提取 ISBN', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'www.so.com') {
          return http.Response(
            '<html><body>儿童五步学画 植物 王翠 著 湖北美术出版社 '
            'ISBN:9787539472072 孔夫子旧书网</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });
      final lookup = PublicIsbnLookup(client: client);
      final result = await lookup.lookup(title: '儿童五步学画');
      expect(result, isNotEmpty);
      expect(result.first.isbn, '9787539472072');
      expect(requests.any((r) => r.url.host == 'www.so.com'), isTrue);
    });
  });

  group('客户端外部 ISBN 查找', () {
    test('parses Google Books and falls back to Open Library', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          if (request.url.queryParameters['q']!.contains('五步学画')) {
            return _jsonResponse({
              'items': [
                {
                  'volumeInfo': {
                    'title': '儿童五步学画',
                    'authors': ['王翠'],
                    'publisher': '湖北美术出版社',
                    'industryIdentifiers': [
                      {'type': 'ISBN_13', 'identifier': '9787539472072'}
                    ],
                  }
                }
              ]
            }, 200);
          }
          return _jsonResponse({'totalItems': 0}, 200);
        }
        if (request.url.host == 'openlibrary.org') {
          return _jsonResponse({
            'docs': [
              {
                'title': '14只老鼠',
                'author_name': ['岩村和朗'],
                'publisher': ['接力出版社'],
                'isbn': ['9787544812368'],
              }
            ]
          }, 200);
        }
        return _jsonResponse({}, 404);
      });
      final lookup = PublicIsbnLookup(client: client);
      final first = await lookup.lookup(title: '五步学画');
      expect(first.single.isbn, '9787539472072');
      expect(first.single.author, '王翠');

      final fallback = await lookup.lookup(title: '14只老鼠');
      expect(fallback.single.isbn, '9787544812368');
      expect(fallback.single.publisher, '接力出版社');
      expect(await lookup.lookup(), isEmpty);
    });
  });
}
