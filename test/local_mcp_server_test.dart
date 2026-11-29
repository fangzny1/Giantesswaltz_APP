import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:giantesswaltz_app/local_mcp_server.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'local MCP requires bearer token and accepts initialize with token',
    () async {
      SharedPreferences.setMockInitialValues({});
      final service = LocalMcpService.instance;
      await service.initialize(autostart: false);

      expect(service.token.value.length, greaterThan(24));
      expect(await service.start(), isTrue);

      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final client = HttpClient();
      try {
        Future<HttpClientResponse> postRpc(
          Map<String, dynamic> payload, {
          bool withToken = true,
          String? sessionId,
        }) async {
          final request = await client.postUrl(
            Uri.parse(service.endpoint.value),
          );
          request.headers.set(
            HttpHeaders.acceptHeader,
            'application/json, text/event-stream',
          );
          request.headers.contentType = ContentType.json;
          if (withToken) {
            request.headers.set(
              HttpHeaders.authorizationHeader,
              'Bearer ${service.token.value}',
            );
          }
          if (sessionId != null) {
            request.headers.set('mcp-session-id', sessionId);
            request.headers.set('mcp-protocol-version', '2025-11-25');
          }
          request.write(jsonEncode(payload));
          return request.close();
        }

        final initializePayload = <String, dynamic>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {
            'protocolVersion': '2025-11-25',
            'capabilities': {},
            'clientInfo': {'name': 'flutter-test', 'version': '1.0.0'},
          },
        };

        final denied = await postRpc(initializePayload, withToken: false);
        expect(denied.statusCode, HttpStatus.forbidden);
        await denied.drain<void>();

        final accepted = await postRpc(initializePayload);
        expect(accepted.statusCode, HttpStatus.ok);
        final sessionId = accepted.headers.value('mcp-session-id');
        expect(sessionId, isNotNull);
        final initBody = await utf8.decoder.bind(accepted).join();
        expect(initBody, contains('giantesswaltz-local'));

        final initialized = await postRpc({
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }, sessionId: sessionId);
        expect(initialized.statusCode, HttpStatus.accepted);
        await initialized.drain<void>();

        final tools = await postRpc({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/list',
          'params': {},
        }, sessionId: sessionId);
        expect(tools.statusCode, HttpStatus.ok);
        final toolsBody = await utf8.decoder.bind(tools).join();
        expect(toolsBody, contains('search_threads'));
        expect(toolsBody, contains('read_thread'));
        expect(toolsBody, contains('fetch_image'));
      } finally {
        client.close(force: true);
        HttpOverrides.global = previousOverrides;
        await service.stop();
      }
    },
  );

  test('parses thread tags metadata text and attachment images', () async {
    final raw = await File(
      'test/fixtures/real_offline_page.json',
    ).readAsString();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final vars = Map<String, dynamic>.from(data['Variables'] as Map);
    final parsed = LocalMcpService.instance.debugParseThreadVariables(
      vars,
      tid: '35440',
    );

    expect(parsed['subject'], '薇塔女神的星铁之旅');
    expect(parsed['tags'], containsAll(['巨大娘', '缩小人', 'Vore', 'GIGA']));
    expect(
      (parsed['tagGroups'] as List).any(
        (group) =>
            group['title'] == '主题' && (group['values'] as List).contains('巨大娘'),
      ),
      isTrue,
    );
    expect(parsed['metadata'], isNotEmpty);
    expect(
      (parsed['metadata'] as List).any(
        (item) => item['title'] == '原作者' && item['value'] == 'DongGua',
      ),
      isTrue,
    );

    final posts = parsed['posts'] as List;
    expect(posts, hasLength(5));
    final firstPost = posts.first as Map;
    expect(firstPost['text'], contains('薇塔女神的星铁之旅'));
    expect(firstPost['images'], hasLength(3));
    expect(
      (firstPost['images'] as List).first,
      contains('https://www.gtsproject.org/waltz/attachment/forum/'),
    );

    final landlordOnly = LocalMcpService.instance.debugParseThreadVariables(
      vars,
      tid: '35440',
      onlyLandlord: true,
    );
    expect(landlordOnly['posts'], hasLength(1));
  });

  test('thread tags separated by nbsp preserve spaces inside a tag', () {
    final parsed = LocalMcpService.instance.debugParseThreadVariables({
      'threadsortshow': {
        'optionlist': [
          {
            'title': '主题',
            'type': 'checkbox',
            'value': 'giantess growth&nbsp;Vore&nbsp;',
          },
        ],
      },
      'thread': {'subject': 't', 'authorid': '1', 'allreplies': '0'},
      'postlist': const [],
    }, tid: '1');

    expect(parsed['tags'], containsAll(['giantess growth', 'Vore']));
  });
}
