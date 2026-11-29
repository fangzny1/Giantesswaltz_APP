import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'forum_model.dart';
import 'http_service.dart';
import 'login_page.dart' show kUserAgent;

/// 本地只读 MCP 服务。
///
/// 安全边界：只监听 127.0.0.1、Bearer Token 鉴权、只暴露搜索/读帖/读图，
/// 不提供任何发帖、回复、编辑、删除或其他写操作。
class LocalMcpService {
  LocalMcpService._();

  static final LocalMcpService instance = LocalMcpService._();

  static const int port = 39281;
  static const String path = '/mcp';
  static const String enabledKey = 'local_mcp_enabled';
  static const String tokenKey = 'local_mcp_token';
  static const String notificationPromptedKey =
      'local_mcp_notification_prompted';
  static const int maxImageBytes = 5 * 1024 * 1024;

  final ValueNotifier<bool> enabled = ValueNotifier(false);
  final ValueNotifier<String> status = ValueNotifier('未启动');
  final ValueNotifier<String> endpoint = ValueNotifier(
    'http://127.0.0.1:$port$path',
  );
  final ValueNotifier<String> token = ValueNotifier('');

  static const MethodChannel _foregroundServiceChannel = MethodChannel(
    'com.example.gw_app/mcp_foreground_service',
  );

  StreamableMcpServer? _server;
  bool _initialized = false;
  final Map<String, _SearchSession> _searchSessions = {};

  /// 搜索比正常浏览更容易触发 Discuz 的 searchctrl，因此单独强制串行低频。
  final _searchThrottle = _McpThrottle(
    maxConcurrent: 1,
    minInterval: const Duration(seconds: 15),
    maxQueue: 2,
  );

  /// 帖子 API 读取串行化，避免 AI 客户端一次性并发刷很多页。
  final _readThrottle = _McpThrottle(
    maxConcurrent: 1,
    minInterval: const Duration(milliseconds: 1200),
    maxQueue: 4,
  );

  /// 图片允许最多 2 张并发，低于普通页面多图浏览的并发强度。
  final _imageThrottle = _McpThrottle(
    maxConcurrent: 2,
    minInterval: const Duration(milliseconds: 350),
    maxQueue: 8,
  );

  Future<void> initialize({bool autostart = true}) async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    var savedToken = prefs.getString(tokenKey) ?? '';
    if (savedToken.length < 24) {
      savedToken = _generateToken();
      await prefs.setString(tokenKey, savedToken);
    }
    token.value = savedToken;

    if (autostart && prefs.getBool(enabledKey) == true) {
      await start();
    }
  }

  Future<bool> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!value) {
      await stop();
      await prefs.setBool(enabledKey, false);
      return true;
    }

    final ok = await start(requestNotificationPermission: true);
    await prefs.setBool(enabledKey, ok);
    return ok;
  }

  Future<bool> start({bool requestNotificationPermission = false}) async {
    await initialize(autostart: false);
    if (_server != null) return true;

    try {
      status.value = '正在启动…';
      final server = StreamableMcpServer(
        serverFactory: (_) => _createMcpServer(),
        host: '127.0.0.1',
        port: port,
        path: path,
        authenticator: _authenticate,
        enableDnsRebindingProtection: true,
        allowedHosts: const {'127.0.0.1', 'localhost'},
      );
      await server.start();
      _server = server;
      endpoint.value = 'http://127.0.0.1:${server.boundPort}$path';
      enabled.value = true;
      status.value = '运行中（仅本机回环）';
      await _startAndroidForegroundService(
        requestPermission: requestNotificationPermission,
      );
      print('🤖 [MCP] 本地只读服务已启动: ${endpoint.value}');
      return true;
    } catch (e) {
      enabled.value = false;
      status.value = '启动失败：$e';
      print('❌ [MCP] 启动失败: $e');
      try {
        await _server?.stop();
      } catch (_) {}
      _server = null;
      return false;
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      try {
        await server.stop();
      } catch (_) {}
    }
    await _stopAndroidForegroundService();
    enabled.value = false;
    status.value = '已停止';
  }

  Future<void> _startAndroidForegroundService({
    bool requestPermission = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      final notificationStatus = await Permission.notification.status;
      final prefs = await SharedPreferences.getInstance();
      final alreadyPrompted = prefs.getBool(notificationPromptedKey) == true;
      if ((requestPermission || !alreadyPrompted) &&
          notificationStatus.isDenied) {
        await Permission.notification.request();
        await prefs.setBool(notificationPromptedKey, true);
      }
      await _foregroundServiceChannel.invokeMethod('start');
    } catch (e) {
      print('⚠️ [MCP] 前台服务启动失败，MCP 仍会在应用存活期间运行: $e');
    }
  }

  Future<void> _stopAndroidForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _foregroundServiceChannel.invokeMethod('stop');
    } catch (e) {
      print('⚠️ [MCP] 前台服务停止失败: $e');
    }
  }

  Future<void> regenerateToken() async {
    final next = _generateToken();
    token.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(tokenKey, next);
  }

  String get maskedToken {
    final value = token.value;
    if (value.length <= 10) return '••••••••';
    return '${value.substring(0, 6)}…${value.substring(value.length - 4)}';
  }

  bool _authenticate(dynamic request) {
    final httpRequest = request as HttpRequest;
    final auth =
        httpRequest.headers.value(HttpHeaders.authorizationHeader) ?? '';
    final expected = 'Bearer ${token.value}';
    return auth.length == expected.length &&
        _constantTimeEquals(auth, expected);
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  String _generateToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  McpServer _createMcpServer() {
    final server = McpServer(
      Implementation(
        name: 'giantesswaltz-local',
        title: 'GiantessWaltz 本地只读接口',
        version: kAppVersion.replaceFirst('v', ''),
        description: 'GiantessWaltz 第三方客户端内置的本地只读 MCP 服务',
      ),
      options: const McpServerOptions(
        protocol: McpProtocol.stable,
        instructions:
            '这是 GiantessWaltz 论坛客户端的本地只读 MCP。只能搜索帖子、读取帖子内容/标签/元数据和下载论坛图片；'
            '不要尝试发帖、回复、编辑或删除。搜索请求被限制为至少 15 秒一次，正文读取串行限流，图片最多 2 并发。',
      ),
    );

    server.registerTool(
      'search_threads',
      title: '搜索论坛帖子',
      description:
          '按关键词搜索 GiantessWaltz 论坛帖子。返回 tid、标题、作者、摘要和链接。'
          '这是只读搜索；为遵守论坛搜索频率，全局至少 15 秒一次。',
      inputSchema: JsonSchema.object(
        properties: {
          'query': JsonSchema.string(
            minLength: 1,
            description: '搜索关键词，例如作品名、作者名、标签关键词',
          ),
          'page': JsonSchema.integer(
            minimum: 1,
            maximum: 20,
            defaultValue: 1,
            description: '搜索结果页码，从 1 开始。翻到第 2 页及以后时优先传 searchId',
          ),
          'searchId': JsonSchema.string(
            pattern: r'^\d+$',
            description: 'Discuz 搜索会话 ID。第一页结果会返回 searchId；翻页时原样传回，避免重新触发搜索',
          ),
          'maxResults': JsonSchema.integer(
            minimum: 1,
            maximum: 20,
            defaultValue: 10,
            description: '最多返回多少条结果',
          ),
        },
        required: ['query'],
      ),
      annotations: const ToolAnnotations(
        title: '搜索论坛帖子',
        readOnlyHint: true,
        openWorldHint: true,
      ),
      callback: _searchThreads,
    );

    server.registerTool(
      'read_thread',
      title: '读取帖子内容',
      description:
          '读取指定 tid 帖子某一页的正文、楼主标签、模板元数据和图片地址。'
          '可选择嵌入少量图片。正文读取为串行限流，避免给论坛造成异常压力。',
      inputSchema: JsonSchema.object(
        properties: {
          'tid': JsonSchema.string(
            pattern: r'^\d+$',
            description: '帖子 tid，例如 search_threads 返回的 tid',
          ),
          'page': JsonSchema.integer(
            minimum: 1,
            maximum: 999,
            defaultValue: 1,
            description: '帖子页码，从 1 开始',
          ),
          'onlyLandlord': JsonSchema.boolean(
            defaultValue: false,
            description: '只看楼主（在原始页码内过滤，不会重排分页）。适合长篇小说/连载正文。',
          ),
          'includeImages': JsonSchema.boolean(
            defaultValue: false,
            description: '是否把少量图片作为 MCP image content 嵌入返回',
          ),
          'maxImages': JsonSchema.integer(
            minimum: 0,
            maximum: 4,
            defaultValue: 2,
            description: '最多嵌入多少张图片，0-4。图片 URL 不受此限制，仍会在结构化结果中列出。',
          ),
          'maxChars': JsonSchema.integer(
            minimum: 1000,
            maximum: 60000,
            defaultValue: 20000,
            description: '正文文本最多返回多少字符，超出会标记截断',
          ),
        },
        required: ['tid'],
      ),
      annotations: const ToolAnnotations(
        title: '读取帖子内容',
        readOnlyHint: true,
        openWorldHint: true,
      ),
      callback: _readThread,
    );

    server.registerTool(
      'fetch_image',
      title: '读取论坛图片',
      description:
          '下载一张 GiantessWaltz/GTSWaltz 论坛或其附件域名上的图片并作为 MCP image content 返回。'
          '只允许论坛相关域名，最大 5MiB，主要用于读取 read_thread 发现的图片。',
      inputSchema: JsonSchema.object(
        properties: {
          'url': JsonSchema.string(
            minLength: 1,
            description: '图片 URL，可传入 read_thread 返回的图片地址',
          ),
        },
        required: ['url'],
      ),
      annotations: const ToolAnnotations(
        title: '读取论坛图片',
        readOnlyHint: true,
        openWorldHint: true,
      ),
      callback: _fetchImage,
    );

    return server;
  }

  Future<CallToolResult> _searchThreads(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    final query = (args['query'] ?? '').toString().trim();
    final page = _intArg(args['page'], 1).clamp(1, 20);
    final maxResults = _intArg(args['maxResults'], 10).clamp(1, 20);
    final rawSearchId = (args['searchId'] ?? '').toString().trim();
    if (query.isEmpty) return _toolError('搜索关键词不能为空');
    if (rawSearchId.isNotEmpty && !RegExp(r'^\d+$').hasMatch(rawSearchId)) {
      return _toolError('searchId 必须是数字');
    }

    try {
      final baseUrl = currentBaseUrl.value;
      final cacheKey = '$baseUrl|${query.toLowerCase()}';
      final cached = _searchSessions[cacheKey];
      final cachedSearchId =
          cached != null &&
              DateTime.now().difference(cached.createdAt) <
                  const Duration(minutes: 50)
          ? cached.searchId
          : null;
      final searchId = rawSearchId.isNotEmpty ? rawSearchId : cachedSearchId;
      if (page > 1 && searchId == null) {
        return _toolError(
          'Discuz 搜索翻页需要 searchId；请先搜索第 1 页，再把结果中的 searchId 传回',
        );
      }

      final encodedQuery = Uri.encodeComponent(query);
      final url = searchId == null
          ? '${baseUrl}search.php?mod=forum&searchsubmit=yes&srchtxt=$encodedQuery&mobile=no'
          : '${baseUrl}search.php?mod=forum&searchid=$searchId&orderby=lastpost&ascdesc=desc&searchsubmit=yes&kw=$encodedQuery&page=$page&mobile=no';

      final html = await _searchThrottle.run(() => HttpService().getHtml(url));
      final document = html_parser.parse(html);
      final items = <Map<String, dynamic>>[];

      for (final li in document.querySelectorAll('li.pbw')) {
        final titleNode = li.querySelector('h3.xs3 a');
        if (titleNode == null) continue;
        final href = titleNode.attributes['href'] ?? '';
        final tid =
            RegExp(r'tid=(\d+)').firstMatch(href)?.group(1) ??
            RegExp(r'thread-(\d+)').firstMatch(href)?.group(1) ??
            '';
        if (tid.isEmpty) continue;

        final authorLink = li.querySelector('p a[href*="uid="]');
        final authorHref = authorLink?.attributes['href'] ?? '';
        final authorId =
            RegExp(r'uid[=-](\d+)').firstMatch(authorHref)?.group(1) ?? '0';

        var snippet = '';
        for (final p in li.querySelectorAll('p')) {
          final text = _collapseWhitespace(p.text);
          if (text.length > snippet.length &&
              !text.contains(authorLink?.text.trim() ?? '\u0000')) {
            snippet = text;
          }
        }

        items.add({
          'tid': tid,
          'title': _collapseWhitespace(titleNode.text),
          'author': authorLink?.text.trim() ?? '未知',
          'authorId': authorId,
          'snippet': snippet,
          'url': _absoluteUrl(href),
        });
        if (items.length >= maxResults) break;
      }

      final nextHref = document.querySelector('.pg .nxt')?.attributes['href'];
      final discoveredSearchId =
          RegExp(r'searchid=(\d+)').firstMatch(html)?.group(1) ?? searchId;
      if (discoveredSearchId != null) {
        _searchSessions[cacheKey] = _SearchSession(discoveredSearchId);
        if (_searchSessions.length > 20) {
          _searchSessions.remove(_searchSessions.keys.first);
        }
      }
      final nextPage = nextHref == null
          ? null
          : int.tryParse(
                  RegExp(r'[?&]page=(\d+)').firstMatch(nextHref)?.group(1) ??
                      '',
                ) ??
                page + 1;
      final alert = _collapseWhitespace(
        document
                .querySelector('.alert_info, .alert_error, #messagetext')
                ?.text ??
            '',
      );
      final result = <String, dynamic>{
        'query': query,
        'page': page,
        'searchId': ?discoveredSearchId,
        'count': items.length,
        'results': items,
        'hasNextPage': nextHref != null && nextHref.isNotEmpty,
        if (nextHref != null && nextHref.isNotEmpty) 'nextPage': nextPage,
        if (alert.isNotEmpty) 'forumNotice': alert,
        'rateLimit': 'MCP 搜索全局串行，且至少间隔 15 秒；论坛本身也可能有 searchctrl 限制。',
      };

      return CallToolResult(
        content: [TextContent(text: _searchMarkdown(result))],
        structuredContent: result,
        hasStructuredContent: true,
      );
    } catch (e) {
      return _toolError('搜索失败：$e');
    }
  }

  Future<CallToolResult> _readThread(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    final tid = (args['tid'] ?? '').toString().trim();
    final page = _intArg(args['page'], 1).clamp(1, 999);
    final onlyLandlord = args['onlyLandlord'] == true;
    final includeImages = args['includeImages'] == true;
    final maxImages = _intArg(args['maxImages'], 2).clamp(0, 4);
    final maxChars = _intArg(args['maxChars'], 20000).clamp(1000, 60000);
    if (!RegExp(r'^\d+$').hasMatch(tid)) return _toolError('tid 必须是数字');

    try {
      final apiUrl =
          '${currentBaseUrl.value}api/mobile/index.php?version=4&module=viewthread&tid=$tid&page=$page';
      final data = await _readThrottle.run(() => _getApiJson(apiUrl));
      if (data['Message'] != null && data['Variables'] == null) {
        return _toolError('论坛返回：${data['Message']?['messagestr'] ?? '无法读取帖子'}');
      }
      final vars = data['Variables'];
      if (vars is! Map) return _toolError('帖子数据格式异常：缺少 Variables');

      final parsed = _parseThreadVariables(
        Map<String, dynamic>.from(vars),
        tid: tid,
        requestedPage: page,
        onlyLandlord: onlyLandlord,
        maxChars: maxChars,
      );

      final imageUrls = <String>[];
      for (final post in parsed.posts) {
        imageUrls.addAll(post.images);
      }
      final uniqueImages = imageUrls.toSet().toList();
      final selectedImages = includeImages
          ? uniqueImages.take(maxImages).toList()
          : <String>[];

      final fetchedImages = includeImages && selectedImages.isNotEmpty
          ? await Future.wait(
              selectedImages.map(
                (url) => _imageThrottle.run(() async {
                  try {
                    return await _fetchImageData(url);
                  } catch (e) {
                    return _FetchedImage.error(url, e.toString());
                  }
                }),
              ),
            )
          : <_FetchedImage>[];

      final imageErrors = fetchedImages
          .where((img) => img.error != null)
          .map((img) => {'url': img.url, 'error': img.error})
          .toList();
      final imageBlocks = fetchedImages
          .where((img) => img.error == null)
          .map(
            (img) => ImageContent(
              data: base64Encode(img.bytes),
              mimeType: img.mimeType,
              meta: {'sourceUrl': img.url},
            ),
          )
          .toList();

      final result = <String, dynamic>{
        'tid': tid,
        'subject': parsed.subject,
        'author': parsed.author,
        'authorId': parsed.authorId,
        'page': parsed.page,
        'totalPages': parsed.totalPages,
        'onlyLandlord': onlyLandlord,
        'tags': parsed.tags,
        'tagGroups': parsed.tagGroups,
        'metadata': parsed.metadata,
        'posts': [
          for (final post in parsed.posts)
            {
              'pid': post.pid,
              'floor': post.floor,
              'author': post.author,
              'authorId': post.authorId,
              'time': post.time,
              'text': post.text,
              'images': post.images,
              'truncated': post.truncated,
            },
        ],
        'imageUrls': uniqueImages,
        'embeddedImageCount': imageBlocks.length,
        if (imageErrors.isNotEmpty) 'imageErrors': imageErrors,
        'rateLimit': '正文 API 串行读取且至少间隔 1.2 秒；图片最多 2 并发、启动间隔 350ms。',
      };

      return CallToolResult(
        content: [
          TextContent(text: _threadMarkdown(result)),
          ...imageBlocks,
        ],
        structuredContent: result,
        hasStructuredContent: true,
      );
    } catch (e) {
      return _toolError('读取帖子失败：$e');
    }
  }

  Future<CallToolResult> _fetchImage(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    final rawUrl = (args['url'] ?? '').toString().trim();
    if (rawUrl.isEmpty) return _toolError('图片 URL 不能为空');

    try {
      final image = await _imageThrottle.run(() => _fetchImageData(rawUrl));
      final result = <String, dynamic>{
        'url': image.url,
        'mimeType': image.mimeType,
        'bytes': image.bytes.length,
      };
      return CallToolResult(
        content: [
          TextContent(
            text:
                '图片已读取：${image.url}\nMIME: ${image.mimeType}\n大小: ${image.bytes.length} bytes',
          ),
          ImageContent(
            data: base64Encode(image.bytes),
            mimeType: image.mimeType,
            meta: {'sourceUrl': image.url},
          ),
        ],
        structuredContent: result,
        hasStructuredContent: true,
      );
    } catch (e) {
      return _toolError('读取图片失败：$e');
    }
  }

  Future<Map<String, dynamic>> _getApiJson(String url) async {
    var body = (await HttpService().getHtml(url)).trim();
    dynamic decoded = jsonDecode(body);
    if (decoded is String) decoded = jsonDecode(decoded);
    if (decoded is! Map) throw 'API 返回不是 JSON 对象';
    return Map<String, dynamic>.from(decoded);
  }

  _ParsedThread _parseThreadVariables(
    Map<String, dynamic> vars, {
    required String tid,
    required int requestedPage,
    required bool onlyLandlord,
    required int maxChars,
  }) {
    final extractedTags = <String>[];
    final extractedTagGroups = <Map<String, dynamic>>[];
    final extractedMetadata = <Map<String, String>>[];
    final sortShow = vars['threadsortshow'];
    final optionList = sortShow is Map ? sortShow['optionlist'] : null;
    if (optionList is List) {
      for (final rawOption in optionList) {
        if (rawOption is! Map) continue;
        final title = rawOption['title']?.toString() ?? '';
        final rawValue = rawOption['value']?.toString() ?? '';
        final type = rawOption['type']?.toString() ?? '';
        if (title.isEmpty || rawValue.trim().isEmpty || rawValue == '&nbsp;') {
          continue;
        }
        final cleanValue = _collapseWhitespace(_decodeHtmlText(rawValue));
        if (type == 'checkbox' || type == 'radio' || type == 'select') {
          final parts = _splitThreadSortValues(rawValue);
          extractedTags.addAll(parts);
          extractedTagGroups.add({
            'title': title,
            'type': type,
            'values': parts,
          });
        } else {
          extractedMetadata.add({'title': title, 'value': cleanValue});
        }
      }
    }

    final threadInfo = vars['thread'] is Map
        ? Map<String, dynamic>.from(vars['thread'] as Map)
        : <String, dynamic>{};
    final landlordId = threadInfo['authorid']?.toString() ?? '';
    final ppp = int.tryParse(vars['ppp']?.toString() ?? '10') ?? 10;
    final allReplies =
        int.tryParse(threadInfo['allreplies']?.toString() ?? '0') ?? 0;
    var totalPages = ((allReplies + 1) / ppp).ceil();
    if (totalPages < 1) totalPages = 1;
    final apiPage =
        int.tryParse(vars['page']?.toString() ?? '') ?? requestedPage;

    final rawPostList = vars['postlist'];
    Iterable<dynamic> rawPosts = const [];
    if (rawPostList is List) {
      rawPosts = rawPostList;
    } else if (rawPostList is Map) {
      rawPosts = rawPostList.values;
    }

    final posts = <_ParsedPost>[];
    var charBudget = maxChars;
    for (final rawPost in rawPosts) {
      if (rawPost is! Map) continue;
      final post = Map<String, dynamic>.from(rawPost);
      final authorId = post['authorid']?.toString() ?? '';
      if (onlyLandlord && landlordId.isNotEmpty && authorId != landlordId) {
        continue;
      }

      var contentHtml = post['message']?.toString() ?? '';
      final attachmentImages = <String>[];
      final attachments = post['attachments'];
      if (attachments is Map) {
        for (final rawAttach in attachments.values) {
          if (rawAttach is! Map) continue;
          final attachUrl =
              '${rawAttach['url'] ?? ''}${rawAttach['attachment'] ?? ''}';
          final isImage =
              (rawAttach['isimage'] != '0' && rawAttach['isimage'] != 0) ||
              rawAttach['attachimg'] == '1' ||
              rawAttach['attachimg'] == 1;
          if (isImage && attachUrl.isNotEmpty) {
            attachmentImages.add(_absoluteUrl(attachUrl));
          }
        }
      }

      contentHtml = _cleanApiHtml(contentHtml);
      final htmlImages = _extractImages(contentHtml);
      final images = <String>{...htmlImages, ...attachmentImages}.toList();
      var text = _htmlToText(contentHtml);
      var truncated = false;
      if (charBudget <= 0) {
        text = '';
        truncated = true;
      } else if (text.length > charBudget) {
        text = '${text.substring(0, charBudget)}\n\n[本楼层因 maxChars 限制被截断]';
        truncated = true;
        charBudget = 0;
      } else {
        charBudget -= text.length;
      }

      posts.add(
        _ParsedPost(
          pid: post['pid']?.toString() ?? '',
          floor: '${post['number'] ?? '?'}楼',
          author: post['author']?.toString() ?? '未知',
          authorId: authorId,
          time: _collapseWhitespace(
            _decodeHtmlText(post['dateline']?.toString() ?? ''),
          ),
          text: text,
          images: images,
          truncated: truncated,
        ),
      );
    }

    posts.sort((a, b) {
      final floorA =
          int.tryParse(a.floor.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final floorB =
          int.tryParse(b.floor.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      return floorA.compareTo(floorB);
    });

    return _ParsedThread(
      subject: _decodeHtmlText(threadInfo['subject']?.toString() ?? '帖子 $tid'),
      author: threadInfo['author']?.toString() ?? '未知',
      authorId: landlordId,
      page: apiPage,
      totalPages: totalPages,
      tags: extractedTags.toSet().toList(),
      tagGroups: extractedTagGroups,
      metadata: extractedMetadata,
      posts: posts,
    );
  }

  @visibleForTesting
  Map<String, dynamic> debugParseThreadVariables(
    Map<String, dynamic> vars, {
    required String tid,
    int requestedPage = 1,
    bool onlyLandlord = false,
    int maxChars = 20000,
  }) {
    final parsed = _parseThreadVariables(
      vars,
      tid: tid,
      requestedPage: requestedPage,
      onlyLandlord: onlyLandlord,
      maxChars: maxChars,
    );
    return {
      'subject': parsed.subject,
      'author': parsed.author,
      'authorId': parsed.authorId,
      'page': parsed.page,
      'totalPages': parsed.totalPages,
      'tags': parsed.tags,
      'tagGroups': parsed.tagGroups,
      'metadata': parsed.metadata,
      'posts': [
        for (final post in parsed.posts)
          {
            'pid': post.pid,
            'floor': post.floor,
            'author': post.author,
            'authorId': post.authorId,
            'time': post.time,
            'text': post.text,
            'images': post.images,
            'truncated': post.truncated,
          },
      ],
    };
  }

  Future<_FetchedImage> _fetchImageData(String inputUrl) async {
    final url = _absoluteUrl(inputUrl);
    final initialUri = Uri.tryParse(url);
    if (initialUri == null || !_isAllowedImageUri(initialUri)) {
      throw '只允许读取论坛及其附件域名图片';
    }
    var imageUri = initialUri;

    final prefs = await SharedPreferences.getInstance();
    final cookie = prefs.getString('saved_cookie_string') ?? '';
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    try {
      late Response<ResponseBody> response;
      var redirectCount = 0;
      while (true) {
        final host = imageUri.host.toLowerCase();
        final isForumSiteHost =
            host == 'giantesswaltz.org' ||
            host.endsWith('.giantesswaltz.org') ||
            host == 'gtswaltz.org' ||
            host.endsWith('.gtswaltz.org');
        final headers = <String, dynamic>{
          'User-Agent': kUserAgent,
          'Referer': currentBaseUrl.value,
        };
        if (isForumSiteHost && cookie.isNotEmpty) {
          headers['Cookie'] = cookie;
        }

        var requestUri = imageUri;
        if (HttpService.useHostsMode && isForumSiteHost) {
          requestUri = imageUri.replace(host: kDirectIp);
          headers['Host'] = imageUri.host;
        }

        response = await dio.get<ResponseBody>(
          requestUri.toString(),
          options: Options(headers: headers),
        );
        final status = response.statusCode ?? 0;
        if (!const {301, 302, 303, 307, 308}.contains(status)) break;
        if (redirectCount >= 3) throw '图片重定向次数过多';
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.trim().isEmpty) {
          throw '图片重定向缺少 Location';
        }
        final nextUri = imageUri.resolve(location.trim());
        if (!_isAllowedImageUri(nextUri)) {
          throw '图片重定向到了非论坛域名，已拒绝';
        }
        imageUri = nextUri;
        redirectCount++;
      }

      if (response.statusCode != 200) {
        throw '图片请求返回 HTTP ${response.statusCode}';
      }
      final body = response.data;
      if (body == null) throw '图片内容为空';

      final contentType = response.headers
          .value(Headers.contentTypeHeader)
          ?.split(';')
          .first
          .trim();
      if (contentType != null &&
          contentType.isNotEmpty &&
          !contentType.startsWith('image/')) {
        throw '响应不是图片 MIME：$contentType';
      }
      if (body.contentLength > maxImageBytes) {
        throw '图片超过 5MiB 限制（${body.contentLength} bytes）';
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (builder.length + chunk.length > maxImageBytes) {
          throw '图片超过 5MiB 限制';
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) throw '图片内容为空';

      final mimeType = contentType == null || contentType.isEmpty
          ? _guessImageMime(imageUri.path)
          : contentType;
      return _FetchedImage(
        url: imageUri.toString(),
        bytes: bytes,
        mimeType: mimeType,
      );
    } finally {
      dio.close(force: true);
    }
  }

  bool _isAllowedImageUri(Uri uri) {
    final isHttp = uri.scheme == 'http' || uri.scheme == 'https';
    final isNormalPort = uri.port == 80 || uri.port == 443;
    return isHttp &&
        uri.userInfo.isEmpty &&
        isNormalPort &&
        _isForumHost(uri.host);
  }

  bool _isForumHost(String host) {
    final h = host.toLowerCase();
    return h == 'giantesswaltz.org' ||
        h.endsWith('.giantesswaltz.org') ||
        h == 'gtswaltz.org' ||
        h.endsWith('.gtswaltz.org') ||
        h == 'gtsproject.org' ||
        h.endsWith('.gtsproject.org');
  }

  String _guessImageMime(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    return 'image/jpeg';
  }

  String _absoluteUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return value;
    final base = Uri.parse(currentBaseUrl.value);
    if (value.startsWith('//')) return '${base.scheme}:$value';
    return base.resolve(value).toString();
  }

  String _cleanApiHtml(String html) {
    html = html
        .replaceAll('&amp;quot;', '"')
        .replaceAll('&amp;amp;', '&')
        .replaceAll('&amp;lt;', '<')
        .replaceAll('&amp;gt;', '>')
        .replaceAll('&amp;nbsp;', ' ')
        .replaceAll('&quot;', '"');
    return html
        .replaceAll('src="static/', 'src="${currentBaseUrl.value}static/')
        .replaceAll(
          'src="data/attachment/',
          'src="${currentBaseUrl.value}data/attachment/',
        )
        .replaceAll('\r\n', '<br/>')
        .replaceAll('\n', '<br/>');
  }

  List<String> _extractImages(String html) {
    final fragment = html_parser.parseFragment(html);
    final urls = <String>[];
    for (final img in fragment.querySelectorAll('img')) {
      final src = img.attributes['src'] ?? '';
      if (src.isEmpty) continue;
      if (src.contains('static/image/smiley') ||
          src.contains('static/image/common')) {
        continue;
      }
      urls.add(_absoluteUrl(src));
    }
    return urls;
  }

  String _htmlToText(String html) {
    final withBreaks = html
        .replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</\s*p\s*>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'</\s*div\s*>', caseSensitive: false), '\n')
        .replaceAll(
          RegExp(r'</\s*blockquote\s*>', caseSensitive: false),
          '\n\n',
        );
    final text = html_parser.parseFragment(withBreaks).text ?? '';
    return text
        .replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ')
        .replaceAll(RegExp(r'\n\s+'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  List<String> _splitThreadSortValues(String rawValue) {
    final normalized = rawValue.replaceAll('&amp;nbsp;', '&nbsp;');
    final separator = RegExp('(?:&nbsp;|\\u00A0)+');
    final parts = separator.hasMatch(normalized)
        ? normalized.split(separator)
        : [normalized];
    return parts
        .map((part) => _collapseWhitespace(_decodeHtmlText(part)))
        .where((part) => part.isNotEmpty)
        .toList();
  }

  String _decodeHtmlText(String value) {
    return (html_parser.parseFragment(value).text ?? value).replaceAll(
      '\u00A0',
      ' ',
    );
  }

  String _collapseWhitespace(String value) {
    return value
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  int _intArg(dynamic value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  String _searchMarkdown(Map<String, dynamic> result) {
    final buffer = StringBuffer()
      ..writeln('# 论坛搜索：${result['query']}（第 ${result['page']} 页）')
      ..writeln();
    if (result['searchId'] != null) {
      buffer.writeln('searchId: `${result['searchId']}`（翻页时原样传回）\n');
    }
    if (result['hasNextPage'] == true) {
      buffer.writeln('下一页：第 ${result['nextPage']} 页\n');
    }
    final results = result['results'] as List;
    if (results.isEmpty) {
      buffer.writeln('没有找到结果。');
    } else {
      for (final item in results.cast<Map>()) {
        buffer.writeln(
          '- [${item['title']}](${item['url']})  \n'
          '  tid: `${item['tid']}`，作者：${item['author']}'
          '${(item['snippet'] ?? '').toString().isEmpty ? '' : '  \n  摘要：${item['snippet']}'}',
        );
      }
    }
    if (result['forumNotice'] != null) {
      buffer.writeln('\n论坛提示：${result['forumNotice']}');
    }
    buffer.writeln('\n限流：${result['rateLimit']}');
    return buffer.toString();
  }

  String _threadMarkdown(Map<String, dynamic> result) {
    final tags = (result['tags'] as List).join('、');
    final buffer = StringBuffer()
      ..writeln('# ${result['subject']}')
      ..writeln()
      ..writeln(
        'tid: `${result['tid']}`，作者：${result['author']}，页码：${result['page']}/${result['totalPages']}',
      );
    if (tags.isNotEmpty) buffer.writeln('\n标签：$tags');
    final tagGroups = result['tagGroups'] as List? ?? const [];
    if (tagGroups.isNotEmpty) {
      buffer.writeln('\n标签分组：');
      for (final group in tagGroups.cast<Map>()) {
        buffer.writeln(
          '- ${group['title']}：${(group['values'] as List).join('、')}',
        );
      }
    }
    final metadata = result['metadata'] as List;
    if (metadata.isNotEmpty) {
      buffer.writeln('\n## 附加信息');
      for (final item in metadata.cast<Map>()) {
        buffer.writeln('- ${item['title']}：${item['value']}');
      }
    }
    buffer.writeln('\n## 正文');
    final posts = result['posts'] as List;
    if (posts.isEmpty) {
      buffer.writeln('（当前筛选条件下没有楼层内容）');
    }
    for (final post in posts.cast<Map>()) {
      buffer.writeln(
        '\n### ${post['floor']} · ${post['author']} · ${post['time']}',
      );
      if ((post['text'] ?? '').toString().trim().isNotEmpty) {
        buffer.writeln('\n${post['text']}');
      } else {
        buffer.writeln('\n（无文字内容或已因 maxChars 截断）');
      }
      final images = post['images'] as List;
      if (images.isNotEmpty) {
        buffer.writeln('\n图片：');
        for (final image in images) {
          buffer.writeln('- $image');
        }
      }
    }
    if ((result['embeddedImageCount'] ?? 0) as int > 0) {
      buffer.writeln(
        '\n另有 ${result['embeddedImageCount']} 张图片已作为 MCP image content 嵌入返回。',
      );
    }
    buffer.writeln('\n限流：${result['rateLimit']}');
    return buffer.toString();
  }

  CallToolResult _toolError(String message) {
    return CallToolResult(content: [TextContent(text: message)], isError: true);
  }
}

class _SearchSession {
  _SearchSession(this.searchId) : createdAt = DateTime.now();

  final String searchId;
  final DateTime createdAt;
}

class _ParsedThread {
  _ParsedThread({
    required this.subject,
    required this.author,
    required this.authorId,
    required this.page,
    required this.totalPages,
    required this.tags,
    required this.tagGroups,
    required this.metadata,
    required this.posts,
  });

  final String subject;
  final String author;
  final String authorId;
  final int page;
  final int totalPages;
  final List<String> tags;
  final List<Map<String, dynamic>> tagGroups;
  final List<Map<String, String>> metadata;
  final List<_ParsedPost> posts;
}

class _ParsedPost {
  _ParsedPost({
    required this.pid,
    required this.floor,
    required this.author,
    required this.authorId,
    required this.time,
    required this.text,
    required this.images,
    required this.truncated,
  });

  final String pid;
  final String floor;
  final String author;
  final String authorId;
  final String time;
  final String text;
  final List<String> images;
  final bool truncated;
}

class _FetchedImage {
  _FetchedImage({
    required this.url,
    required this.bytes,
    required this.mimeType,
  }) : error = null;

  _FetchedImage.error(this.url, this.error)
    : bytes = Uint8List(0),
      mimeType = '';

  final String url;
  final Uint8List bytes;
  final String mimeType;
  final String? error;
}

/// 简单异步限流器：限制并发数，并限制任务启动间隔。
class _McpThrottle {
  _McpThrottle({
    required this.maxConcurrent,
    required this.minInterval,
    this.maxQueue = 8,
  });

  final int maxConcurrent;
  final Duration minInterval;
  final int maxQueue;
  final Queue<Future<void> Function()> _queue = Queue();
  int _running = 0;
  DateTime _lastStart = DateTime.fromMillisecondsSinceEpoch(0);
  bool _pumpScheduled = false;

  Future<T> run<T>(Future<T> Function() action) {
    if (_queue.length >= maxQueue) {
      throw 'MCP 请求排队过多，请等待当前请求完成后再试';
    }
    final completer = Completer<T>();
    _queue.add(() async {
      try {
        completer.complete(await action());
      } catch (e, stack) {
        completer.completeError(e, stack);
      }
    });
    _pump();
    return completer.future;
  }

  void _pump() {
    if (_running >= maxConcurrent || _queue.isEmpty) return;
    final now = DateTime.now();
    final earliest = _lastStart.add(minInterval);
    if (now.isBefore(earliest)) {
      if (!_pumpScheduled) {
        _pumpScheduled = true;
        Future.delayed(earliest.difference(now), () {
          _pumpScheduled = false;
          _pump();
        });
      }
      return;
    }

    final job = _queue.removeFirst();
    _running++;
    _lastStart = DateTime.now();
    job().whenComplete(() {
      _running--;
      _pump();
    });
  }
}
