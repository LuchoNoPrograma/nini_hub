import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/providers/antigravity/agy_auth_login_client.dart';
import 'package:nini_hub/providers/antigravity/agy_usage_client.dart';
import 'package:path/path.dart' as p;

final _now = DateTime.utc(2026, 11, 29, 11, 35);

const _usagePayload = {
  'conversation_id': '',
  'status': 'SUCCESS',
  'command': {
    'name': 'usage',
    'data': {
      'groups': [
        {
          'name': 'Gemini Models',
          'buckets': [
            {
              'id': 'gemini-weekly',
              'name': 'Weekly Limit Remaining',
              'window': 'weekly',
              'remaining_fraction': 0.97,
              'reset_time': '2026-12-06T10:53:03Z',
            },
            {
              'id': 'gemini-5h',
              'name': 'Five Hour Limit Remaining',
              'window': '5h',
              'remaining_fraction': 0.89,
              'reset_time': '2026-11-29T15:53:03Z',
            },
          ],
        },
        {
          'name': 'Claude and GPT models',
          'buckets': [
            {
              'id': '3p-weekly',
              'name': 'Weekly Limit Remaining',
              'window': 'weekly',
              'remaining_fraction': 1,
              'reset_time': '1970-01-01T00:00:00Z',
            },
            {
              'id': '3p-5h',
              'name': 'Five Hour Limit Remaining',
              'window': '5h',
              'remaining_fraction': 1,
              'reset_time': '1970-01-01T00:00:00Z',
            },
          ],
        },
      ],
    },
  },
};

String _fakeJwt(Map<String, dynamic> claims) {
  final header = base64Url
      .encode(utf8.encode('{"alg":"RS256"}'))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(jsonEncode(claims)))
      .replaceAll('=', '');
  return '$header.$payload.sig';
}

void main() {
  late Directory root;
  late Directory profileHome;
  late Profile profile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('nini-hub-agy-usage-');
    profileHome = Directory(p.join(root.path, 'agy-cli', 'luis'))
      ..createSync(recursive: true);
    Directory(p.join(profileHome.path, 'auth')).createSync();
    profile = Profile(
      id: 'agy-luis',
      toolKey: 'agy-cli',
      profileName: 'luis',
      commandName: 'agy-luis',
      displayName: 'Luis',
      profileHome: profileHome.path,
      source: ProfileSource.multiCli,
      kind: ProfileKind.full,
      hasAuthFile: true,
      isAvailable: true,
      isFavorite: false,
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  void writeToken([Object payload = const {'token': 'placeholder'}]) {
    File(
      p.join(profileHome.path, 'auth', 'antigravity-oauth-token'),
    ).writeAsStringSync(payload is String ? payload : jsonEncode(payload));
  }

  test(
    'returns authRequired without invoking agy when token file is missing or empty',
    () async {
      var invoked = false;
      final client = AgyUsageClient(
        now: () => _now,
        processRunner: (_) async {
          invoked = true;
          return const AgyProcessOutput(0, '{}');
        },
      );

      final snapshot = await client.refresh(profile);
      expect(invoked, isFalse);
      expect(snapshot.status, UsageRefreshStatus.authRequired);
      expect(snapshot.errorCode, 'AUTH_REQUIRED');
    },
  );

  test(
    'parses quota buckets in 5h-before-weekly order, drops epoch zero resets, and extracts JWT identity',
    () async {
      writeToken({
        'id_token': _fakeJwt({
          'email': 'luis@example.com',
          'name': 'Luis Antigravity',
        }),
      });
      AgyProcessLaunch? capturedLaunch;
      final client = AgyUsageClient(
        now: () => _now,
        processRunner: (launch) async {
          capturedLaunch = launch;
          return AgyProcessOutput(0, jsonEncode(_usagePayload));
        },
      );

      final snapshot = await client.refresh(profile);
      expect(capturedLaunch?.executable, 'nini-agents');
      expect(capturedLaunch?.arguments, [
        'exec',
        'agy-cli/luis',
        '--',
        '-p',
        '/usage',
        '--output-format',
        'json',
      ]);
      expect(capturedLaunch?.environment, {'MULTICLI_HOME': root.path});
      expect(snapshot.status, UsageRefreshStatus.success);
      expect(snapshot.rateLimitsReadSucceeded, isTrue);
      expect(snapshot.accountEmail, 'luis@example.com');
      expect(snapshot.accountDisplayName, 'Luis Antigravity');
      expect(snapshot.windows, hasLength(4));

      // Within each group, shorter 5h window comes before weekly window.
      expect(snapshot.windows[0].limitId, 'antigravity');
      expect(snapshot.windows[0].windowType, 'primary');
      expect(snapshot.windows[0].limitName, 'Gemini');
      expect(snapshot.windows[0].usedPercent, closeTo(11.0, 0.01));
      expect(snapshot.windows[0].windowDurationMinutes, 300);
      expect(
        snapshot.windows[0].resetsAt,
        DateTime.utc(2026, 11, 29, 15, 53, 3),
      );

      expect(snapshot.windows[1].limitId, 'antigravity');
      expect(snapshot.windows[1].windowType, 'secondary');
      expect(snapshot.windows[1].usedPercent, closeTo(3.0, 0.01));
      expect(snapshot.windows[1].windowDurationMinutes, 10080);
      expect(
        snapshot.windows[1].resetsAt,
        DateTime.utc(2026, 12, 6, 10, 53, 3),
      );

      expect(snapshot.windows[2].limitId, 'antigravity-3p');
      expect(snapshot.windows[2].windowType, 'primary');
      expect(snapshot.windows[2].limitName, 'Claude y GPT');
      expect(snapshot.windows[2].usedPercent, closeTo(0.0, 0.01));
      expect(snapshot.windows[2].resetsAt, isNull);

      expect(snapshot.windows[3].limitId, 'antigravity-3p');
      expect(snapshot.windows[3].windowType, 'secondary');
      expect(snapshot.windows[3].resetsAt, isNull);
    },
  );

  test(
    'falls back to Google userinfo endpoint and detects plan from loadCodeAssist',
    () async {
      writeToken({'access_token': 'ya29.fake'});
      Uri? requestedUri;
      Uri? planUri;
      Map<String, String>? planHeaders;
      String? planBody;
      final client = AgyUsageClient(
        now: () => _now,
        processRunner: (_) async =>
            AgyProcessOutput(0, jsonEncode(_usagePayload)),
        httpGet: (uri, headers, timeout) async {
          requestedUri = uri;
          expect(headers['Authorization'], 'Bearer ya29.fake');
          return const AgyHttpResponse(
            200,
            '{"email":"luis@gmail.com","name":"Luis"}',
          );
        },
        httpPost: (uri, headers, body, timeout) async {
          planUri = uri;
          planHeaders = headers;
          planBody = body;
          return const AgyHttpResponse(
            200,
            '{"currentTier":{"id":"free-tier","name":"Antigravity"},'
            '"paidTier":{"id":"g1-pro-tier","name":"Google AI Pro"}}',
          );
        },
      );

      final snapshot = await client.refresh(profile);
      expect(requestedUri?.host, 'www.googleapis.com');
      expect(planUri?.path, '/v1internal:loadCodeAssist');
      expect(planHeaders?['Authorization'], 'Bearer ya29.fake');
      expect(planHeaders?['User-Agent'], startsWith('antigravity/'));
      expect(jsonDecode(planBody!), {
        'metadata': {'ideType': 'ANTIGRAVITY'},
      });
      expect(snapshot.status, UsageRefreshStatus.success);
      expect(snapshot.planType, 'Google AI Pro');
      expect(snapshot.accountEmail, 'luis@gmail.com');
      expect(snapshot.accountDisplayName, 'Luis');
    },
  );

  test(
    'detects Free plan from currentTier, reads id_token_email, and falls back across endpoints',
    () async {
      writeToken({
        'id_token_email': 'free@gmail.com',
        'token': {'access_token': 'ya29.free'},
      });
      var userInfoCalled = false;
      final attemptedHosts = <String>[];
      final client = AgyUsageClient(
        now: () => _now,
        processRunner: (_) async =>
            AgyProcessOutput(0, jsonEncode(_usagePayload)),
        httpGet: (_, _, _) async {
          userInfoCalled = true;
          return const AgyHttpResponse(500, '');
        },
        httpPost: (uri, headers, body, timeout) async {
          attemptedHosts.add(uri.host);
          if (attemptedHosts.length == 1) {
            return const AgyHttpResponse(503, '');
          }
          return const AgyHttpResponse(
            200,
            '{"currentTier":{"id":"free-tier","name":"Antigravity"}}',
          );
        },
      );

      final snapshot = await client.refresh(profile);
      expect(userInfoCalled, isFalse);
      expect(attemptedHosts, [
        'daily-cloudcode-pa.googleapis.com',
        'cloudcode-pa.googleapis.com',
      ]);
      expect(snapshot.status, UsageRefreshStatus.success);
      expect(snapshot.accountEmail, 'free@gmail.com');
      expect(snapshot.planType, 'Free');
    },
  );

  test(
    'keeps usage successful when loadCodeAssist fails (best-effort plan lookup)',
    () async {
      writeToken({
        'id_token_email': 'luis@gmail.com',
        'token': {'access_token': 'ya29.err'},
      });
      final client = AgyUsageClient(
        now: () => _now,
        processRunner: (_) async =>
            AgyProcessOutput(0, jsonEncode(_usagePayload)),
        httpPost: (_, _, _, _) async => throw const SocketException('offline'),
      );

      final snapshot = await client.refresh(profile);
      expect(snapshot.status, UsageRefreshStatus.success);
      expect(snapshot.planType, isNull);
      expect(snapshot.accountEmail, 'luis@gmail.com');
      expect(snapshot.windows, hasLength(4));
    },
  );

  test('reports TOKEN_EXPIRED when agy prompts for OAuth login', () async {
    writeToken();
    final client = AgyUsageClient(
      now: () => _now,
      processRunner: (_) async => const AgyProcessOutput(
        1,
        'Authentication required. Please visit the URL to log in:\n'
        '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
      ),
    );

    final snapshot = await client.refresh(profile);
    expect(snapshot.status, UsageRefreshStatus.authRequired);
    expect(snapshot.errorCode, 'TOKEN_EXPIRED');
  });

  test(
    'reports RATE_LIMITED with unavailable status for auto-refresh backoff',
    () async {
      writeToken();
      final client = AgyUsageClient(
        now: () => _now,
        processRunner: (_) async => const AgyProcessOutput(
          1,
          '',
          stderr:
              'rpc error: code = RESOURCE_EXHAUSTED desc = 429 too many requests',
        ),
      );

      final snapshot = await client.refresh(profile);
      expect(snapshot.status, UsageRefreshStatus.unavailable);
      expect(snapshot.errorCode, 'RATE_LIMITED');
    },
  );

  test('reports NETWORK_ERROR when agy cannot reach Google endpoints', () async {
    writeToken();
    final client = AgyUsageClient(
      now: () => _now,
      processRunner: (_) async => const AgyProcessOutput(
        1,
        '',
        stderr:
            'Post https://daily-cloudcode-pa.googleapis.com: dial tcp: no such host',
      ),
    );

    final snapshot = await client.refresh(profile);
    expect(snapshot.status, UsageRefreshStatus.error);
    expect(snapshot.errorCode, 'NETWORK_ERROR');
  });

  test('reports timeout cleanly when process runner exceeds timeout', () async {
    writeToken();
    final client = AgyUsageClient(
      now: () => _now,
      timeout: const Duration(milliseconds: 20),
      processRunner: (_) => Completer<AgyProcessOutput>().future,
    );

    final snapshot = await client.refresh(profile);
    expect(snapshot.status, UsageRefreshStatus.timeout);
    expect(snapshot.errorCode, 'TIMEOUT');
  });
}
