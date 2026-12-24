import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'api_exception.dart';

abstract class ImageHosting {
  Future<String> upload({required Uint8List bytes, required String filename});
  Future<void> deleteByUrl(String url);

  /// 确认图片公网 URL 已可访问，必要时切换到可用的 CDN 镜像并返回最终 URL。
  Future<String> waitUntilAvailable(String url);
}

abstract class ImageHostConnectionTester {
  Future<void> testConnection();
}

/// 客户端直传 GitHub 仓库，再通过 jsDelivr 生成公网 URL（零服务端部署）。
class GitHubImageHost implements ImageHosting, ImageHostConnectionTester {
  GitHubImageHost({
    required this.token,
    required this.repo,
    this.branch = 'main',
    http.Client? client,
    DateTime Function()? now,
    this.waitRetryDelay = const Duration(milliseconds: 800),
    this.waitMaxAttempts = 12,
    this.waitTimeout = const Duration(seconds: 15),
    this.uploadMaxAttempts = 4,
    this.uploadRetryDelay = const Duration(milliseconds: 800),
  })  : _client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  final String token;
  final String repo;
  final String branch;
  final http.Client _client;
  final DateTime Function() _now;
  final Duration waitRetryDelay;
  final int waitMaxAttempts;
  final Duration waitTimeout;
  final int uploadMaxAttempts;
  final Duration uploadRetryDelay;
  final Map<String, _UploadedImageMeta> _uploaded = {};

  @override
  Future<String> upload({required Uint8List bytes, required String filename}) async {
    final tokenValue = token.trim();
    final repoValue = repo.trim();
    if (tokenValue.isEmpty || !repoValue.contains('/')) {
      throw ApiException('未配置 GitHub 图床令牌或仓库（设置 → 图片图床）', code: 'NOT_CONFIGURED');
    }
    final branchValue = branch.trim().isEmpty ? 'main' : branch.trim();
    final safeBase = filename
        .replaceAll(RegExp(r'\.[^.]+$'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final name = '${_now().millisecondsSinceEpoch}-${safeBase.isEmpty ? 'image' : safeBase}.jpg';
    final path = 'tasks/$name';
    final uri = Uri.parse('https://api.github.com/repos/$repoValue/contents/${Uri.encodeFull(path)}');
    final headers = {
      'Authorization': 'Bearer $tokenValue',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
      'Content-Type': 'application/json',
    };
    final body = jsonEncode({
      'message': 'upload book image $name',
      'content': base64Encode(bytes),
      'branch': branchValue,
    });
    final attempts = uploadMaxAttempts < 1 ? 1 : uploadMaxAttempts;
    Object? lastError;
    for (var attempt = 0; attempt < attempts; attempt++) {
      http.Response? response;
      try {
        response = await _client.put(uri, headers: headers, body: body).timeout(const Duration(seconds: 30));
      } on TimeoutException {
        lastError = ApiException('GitHub 图床上传超时（第 ${attempt + 1} 次）', code: 'TIMEOUT', statusCode: 408);
      } on http.ClientException catch (e) {
        lastError = ApiException('GitHub 图床上传网络中断（第 ${attempt + 1} 次）：${e.message}', code: 'NETWORK_ERROR');
      } on SocketException catch (e) {
        lastError = ApiException('GitHub 图床上传网络中断（第 ${attempt + 1} 次）：${e.message}', code: 'NETWORK_ERROR');
      } catch (e) {
        lastError = ApiException('GitHub 图床上传失败（第 ${attempt + 1} 次）：$e', code: 'NETWORK_ERROR');
      }
      if (response != null) {
        Map<String, dynamic> parsed = {};
        try {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (decoded is Map<String, dynamic>) parsed = decoded;
        } catch (_) {
          parsed = {};
        }
        final status = response.statusCode;
        if (status >= 200 && status < 300) {
          final commit = parsed['commit'];
          final sha = (commit is Map && commit['sha'] is String) ? commit['sha'] as String : null;
          final ref = sha ?? branchValue;
          final url = 'https://cdn.jsdelivr.net/gh/$repoValue@$ref/$path';
          final content = parsed['content'];
          final contentSha = (content is Map && content['sha'] is String) ? content['sha'] as String : null;
          if (contentSha != null) {
            _uploaded[url] = _UploadedImageMeta(path: path, sha: contentSha);
          }
          return url;
        }
        if (status == 422) {
          // 上一次 PUT 实际已成功但响应中断时，重试会因文件已存在返回 422；复用已上传文件。
          final existingUrl = await _reuseExistingFile(repoValue, path, branchValue, tokenValue);
          if (existingUrl != null) return existingUrl;
        }
        final message = parsed['message']?.toString() ?? 'HTTP $status';
        final error = ApiException(
          'GitHub 图床上传失败：$message',
          code: 'IMAGE_HOST_ERROR',
          statusCode: status,
        );
        if (status == 429 || status >= 500) {
          lastError = error;
        } else {
          throw error;
        }
      }
      if (attempt < attempts - 1) {
        await Future<void>.delayed(uploadRetryDelay * (attempt + 1));
      }
    }
    if (lastError is ApiException) throw lastError;
    throw lastError ?? ApiException('GitHub 图床上传失败', code: 'IMAGE_HOST_ERROR');
  }

  Future<String?> _reuseExistingFile(String repoValue, String path, String branchValue, String tokenValue) async {
    try {
      final getUri = Uri.parse(
        'https://api.github.com/repos/$repoValue/contents/${Uri.encodeFull(path)}?ref=${Uri.encodeQueryComponent(branchValue)}',
      );
      final res = await _client.get(getUri, headers: {
        'Authorization': 'Bearer $tokenValue',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      }).timeout(const Duration(seconds: 15));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is! Map) return null;
      final contentSha = decoded['sha'] is String ? decoded['sha'] as String : null;
      final url = 'https://cdn.jsdelivr.net/gh/$repoValue@$branchValue/$path';
      if (contentSha != null) {
        _uploaded[url] = _UploadedImageMeta(path: path, sha: contentSha);
      }
      return url;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> deleteByUrl(String url) async {
    final tokenValue = token.trim();
    final repoValue = repo.trim();
    final branchValue = branch.trim().isEmpty ? 'main' : branch.trim();
    if (tokenValue.isEmpty || !repoValue.contains('/')) return;
    String? path;
    String? sha;
    final meta = _uploaded[url];
    if (meta != null) {
      path = meta.path;
      sha = meta.sha;
    } else {
      final marker = '/gh/$repoValue@';
      final idx = url.indexOf(marker);
      if (idx >= 0) {
        final after = url.substring(idx + marker.length);
        final slash = after.indexOf('/');
        if (slash >= 0 && slash + 1 < after.length) {
          path = Uri.decodeComponent(after.substring(slash + 1));
        }
      }
    }
    if (path == null || path.isEmpty) return;
    final headers = <String, String>{
      'Authorization': 'Bearer $tokenValue',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    };
    final contentUri = Uri.parse('https://api.github.com/repos/$repoValue/contents/${Uri.encodeFull(path)}');
    if (sha == null) {
      http.Response getRes;
      try {
        getRes = await _client
            .get(Uri.parse('${contentUri.toString()}?ref=${Uri.encodeQueryComponent(branchValue)}'), headers: headers)
            .timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw ApiException('GitHub 删除图片请求超时', code: 'TIMEOUT', statusCode: 408);
      } catch (e) {
        throw ApiException('GitHub 删除图片网络失败：$e', code: 'NETWORK_ERROR');
      }
      if (getRes.statusCode == 404) return;
      if (getRes.statusCode < 200 || getRes.statusCode >= 300) {
        throw ApiException(
          '获取 GitHub 文件信息失败：${_githubMessage(getRes)}',
          code: 'IMAGE_HOST_ERROR',
          statusCode: getRes.statusCode,
        );
      }
      try {
        final decoded = jsonDecode(utf8.decode(getRes.bodyBytes));
        if (decoded is Map && decoded['sha'] is String) sha = decoded['sha'] as String;
      } catch (_) {}
    }
    if (sha == null) return;
    http.Response delRes;
    try {
      delRes = await _client
          .delete(
            contentUri,
            headers: {
              ...headers,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'message': 'delete book image after publish',
              'sha': sha,
              'branch': branchValue,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiException('GitHub 删除图片请求超时', code: 'TIMEOUT', statusCode: 408);
    } catch (e) {
      throw ApiException('GitHub 删除图片网络失败：$e', code: 'NETWORK_ERROR');
    }
    if (delRes.statusCode == 404) return;
    if (delRes.statusCode < 200 || delRes.statusCode >= 300) {
      throw ApiException(
        'GitHub 删除图片失败：${_githubMessage(delRes)}',
        code: 'IMAGE_HOST_ERROR',
        statusCode: delRes.statusCode,
      );
    }
    _uploaded.remove(url);
  }

  static const List<String> _cdnPrefixes = [
    'https://jsd.onmicrosoft.cn/',
    'https://fastly.jsdelivr.net/',
    'https://gcore.jsdelivr.net/',
    'https://jsdelivr.b-cdn.net/',
    'https://cdn.jsdelivr.net/',
    'https://cdn.jsdmirror.com/',
  ];

  String? _preferredCdnHost;

  List<String> _candidateUrls(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return [trimmed];
    final path = uri.path;
    if (!path.startsWith('/gh/')) return [trimmed];
    final suffix = path.substring(1);
    final urls = <String>[];
    final preferred = _preferredCdnHost;
    if (preferred != null) {
      for (final prefix in _cdnPrefixes) {
        if (prefix.contains('://$preferred/')) {
          urls.add('$prefix$suffix');
          break;
        }
      }
    }
    for (final prefix in _cdnPrefixes) {
      final candidate = '$prefix$suffix';
      if (!urls.contains(candidate)) urls.add(candidate);
    }
    return urls;
  }

  Future<_ProbeResult> _probeCdn(String url) async {
    try {
      final res = await _client.get(Uri.parse(url)).timeout(waitTimeout);
      final status = res.statusCode;
      final contentType = (res.headers['content-type'] ?? '').toLowerCase();
      if (status >= 200 && status < 300 && !contentType.contains('html') && !contentType.contains('json')) {
        return const _ProbeResult(ok: true);
      }
      final retryable = status == 404 || status == 408 || status == 429 || status >= 500;
      return _ProbeResult(
        ok: false,
        retryable: retryable,
        error: ApiException('图片 CDN 暂不可用（HTTP $status）', code: 'IMAGE_HOST_ERROR', statusCode: status),
      );
    } on TimeoutException {
      return _ProbeResult(
        ok: false,
        error: ApiException('图片 CDN 访问超时', code: 'TIMEOUT', statusCode: 408),
      );
    } catch (e) {
      return _ProbeResult(
        ok: false,
        error: ApiException('图片 CDN 访问失败：$e', code: 'NETWORK_ERROR'),
      );
    }
  }

  @override
  Future<String> waitUntilAvailable(String url) async {
    final target = url.trim();
    if (target.isEmpty) return target;
    final candidates = _candidateUrls(target);
    final deferred = <String>[];
    Object? lastError;
    for (final candidate in candidates) {
      final probe = await _probeCdn(candidate);
      if (probe.ok) {
        _preferredCdnHost = Uri.parse(candidate).host;
        final meta = _uploaded[target];
        if (meta != null) _uploaded[candidate] = meta;
        return candidate;
      }
      if (probe.retryable) deferred.add(candidate);
      lastError = probe.error ?? lastError;
    }
    if (deferred.isNotEmpty) {
      final attempts = waitMaxAttempts < 1 ? 1 : waitMaxAttempts;
      for (var round = 0; round < attempts; round++) {
        for (final candidate in List<String>.from(deferred)) {
          final probe = await _probeCdn(candidate);
          if (probe.ok) {
            _preferredCdnHost = Uri.parse(candidate).host;
            final meta = _uploaded[target];
            if (meta != null) _uploaded[candidate] = meta;
            return candidate;
          }
          if (!probe.retryable) {
            deferred.remove(candidate);
          }
          lastError = probe.error ?? lastError;
        }
        if (deferred.isEmpty) break;
        if (round < attempts - 1) {
          await Future<void>.delayed(waitRetryDelay);
        }
      }
    }
    throw ApiException(
      '图片 CDN 所有镜像均不可访问（${lastError ?? '未知错误'}）',
      code: 'IMAGE_HOST_ERROR',
    );
  }

  @override
  Future<void> testConnection() async {
    final tokenValue = token.trim();
    final repoValue = repo.trim();
    final branchValue = branch.trim().isEmpty ? 'main' : branch.trim();
    if (tokenValue.isEmpty || !repoValue.contains('/')) {
      throw ApiException('请先填写 GitHub Token 和仓库', code: 'NOT_CONFIGURED');
    }
    final repoRes = await _get(
      Uri.parse('https://api.github.com/repos/$repoValue'),
      tokenValue,
    );
    if (repoRes.statusCode == 401) {
      throw ApiException('GitHub Token 无效或已过期', code: 'IMAGE_HOST_ERROR', statusCode: 401);
    }
    if (repoRes.statusCode == 404) {
      throw ApiException('找不到仓库 $repoValue，或 Token 无权访问', code: 'IMAGE_HOST_ERROR', statusCode: 404);
    }
    if (repoRes.statusCode < 200 || repoRes.statusCode >= 300) {
      throw ApiException(
        'GitHub 连接失败：${_githubMessage(repoRes)}',
        code: 'IMAGE_HOST_ERROR',
        statusCode: repoRes.statusCode,
      );
    }
    var canPush = true;
    try {
      final decoded = jsonDecode(utf8.decode(repoRes.bodyBytes));
      if (decoded is Map && decoded['permissions'] is Map) {
        final perms = decoded['permissions'] as Map;
        canPush = perms['push'] == true;
      }
    } catch (_) {}
    if (!canPush) {
      throw ApiException('Token 对该仓库没有写入权限', code: 'IMAGE_HOST_ERROR');
    }
    final branchRes = await _get(
      Uri.parse('https://api.github.com/repos/$repoValue/branches/${Uri.encodeComponent(branchValue)}'),
      tokenValue,
    );
    if (branchRes.statusCode == 404) {
      throw ApiException('仓库中没有分支 $branchValue', code: 'IMAGE_HOST_ERROR', statusCode: 404);
    }
    if (branchRes.statusCode < 200 || branchRes.statusCode >= 300) {
      throw ApiException(
        'GitHub 分支检查失败：${_githubMessage(branchRes)}',
        code: 'IMAGE_HOST_ERROR',
        statusCode: branchRes.statusCode,
      );
    }
  }

  Future<http.Response> _get(Uri uri, String tokenValue) async {
    try {
      return await _client.get(
        uri,
        headers: {
          'Authorization': 'Bearer $tokenValue',
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
      ).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiException('GitHub 请求超时，请检查网络', code: 'TIMEOUT', statusCode: 408);
    } catch (e) {
      throw ApiException('GitHub 网络连接失败：$e', code: 'NETWORK_ERROR');
    }
  }

  String _githubMessage(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['message'] != null) {
        return decoded['message'].toString();
      }
    } catch (_) {}
    return 'HTTP ${response.statusCode}';
  }
}

class _ProbeResult {
  const _ProbeResult({required this.ok, this.retryable = false, this.error});
  final bool ok;
  final bool retryable;
  final ApiException? error;
}

class _UploadedImageMeta {
  const _UploadedImageMeta({required this.path, required this.sha});
  final String path;
  final String sha;
}
