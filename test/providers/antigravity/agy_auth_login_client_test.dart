import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/features/accounts/data/agy_account_device_auth_gateway.dart';
import 'package:nini_hub/features/accounts/domain/account_device_auth.dart';
import 'package:nini_hub/features/accounts/domain/account_failure.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/providers/antigravity/agy_auth_login_client.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Directory profileHome;
  late Profile profile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('nini-hub-agy-auth-');
    profileHome = Directory(p.join(root.path, 'agy-cli', 'luis'))
      ..createSync(recursive: true);
    profile = Profile(
      id: 'agy-luis',
      toolKey: 'agy-cli',
      profileName: 'luis',
      commandName: 'agy-luis',
      displayName: 'Luis',
      profileHome: profileHome.path,
      source: ProfileSource.multiCli,
      kind: ProfileKind.full,
      hasAuthFile: false,
      isAvailable: true,
      isFavorite: false,
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  test(
    'starts agy acp --login, extracts Google OAuth URL, submits code, and confirms login',
    () async {
      final handle = _FakeAgyProcessHandle();
      AgyProcessLaunch? startedLaunch;
      AgyProcessLaunch? confirmLaunch;

      final client = AgyAuthLoginClient(
        processStarter: (launch) async {
          startedLaunch = launch;
          handle.emitStdout(
            'Open this link in a browser to log in with Google:\n\n'
            '  https://accounts.google.com/o/oauth2/auth?client_id=test&state=abc\n\n'
            'Then paste the authorization code, or the full URL of the page you land on, and press Enter:\n',
          );
          return handle;
        },
        processRunner: (launch) async {
          confirmLaunch = launch;
          return const AgyProcessOutput(
            0,
            '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}',
          );
        },
      );

      final session = await client.start(profile);
      expect(startedLaunch?.executable, 'nini-agents');
      expect(startedLaunch?.arguments, [
        'exec',
        'agy-cli/luis',
        '--',
        'acp',
        '--login',
      ]);
      expect(startedLaunch?.environment, {'MULTICLI_HOME': root.path});
      expect(
        session.verificationUrl,
        'https://accounts.google.com/o/oauth2/auth?client_id=test&state=abc',
      );

      await session.submitCode('4/0AbCdEf');
      expect(handle.writtenLines, ['4/0AbCdEf']);

      handle.complete(0);
      expect(await session.waitForCompletion(), isTrue);
      expect(confirmLaunch?.arguments, [
        'exec',
        'agy-cli/luis',
        '--',
        '-p',
        '/usage',
        '--output-format',
        'json',
      ]);
    },
  );

  test(
    'fails with AGY_LOGIN_UNCONFIRMED when follow-up usage check is not authenticated',
    () async {
      final handle = _FakeAgyProcessHandle();
      final client = AgyAuthLoginClient(
        processStarter: (_) async {
          handle.emitStdout(
            '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
          );
          return handle;
        },
        processRunner: (_) async => const AgyProcessOutput(
          1,
          'Authentication required. Please visit the URL to log in:',
        ),
      );

      final session = await client.start(profile);
      handle.complete(0);

      await expectLater(
        session.waitForCompletion(),
        throwsA(
          isA<AgyAuthLoginFailure>().having(
            (failure) => failure.code,
            'code',
            'AGY_LOGIN_UNCONFIRMED',
          ),
        ),
      );
    },
  );

  test(
    'reports accounts Google has not enabled with the verification page',
    () async {
      const verifyUrl =
          'https://accounts.google.com/v3/signin/continue?flowName=x&plt=y';
      final handle = _FakeAgyProcessHandle();
      final gateway = AgyAccountDeviceAuthGateway(
        AgyAuthLoginClient(
          processStarter: (_) async {
            handle.emitStdout(
              '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
            );
            return handle;
          },
          processRunner: (_) async => const AgyProcessOutput(
            1,
            '{"status":"ERROR","error":"Eligibility check failed: Your current '
            'account is not eligible for Antigravity.\\n$verifyUrl"}',
            stderr:
                'error: Eligibility check failed: Your current account is not '
                'eligible for Antigravity. Verify your account to continue.\n\n'
                'Please verify your account in your browser to continue:\n'
                '$verifyUrl\n',
          ),
        ),
      );

      final session = await gateway.start(profile);
      handle.complete(0);

      await expectLater(
        session.waitForCompletion(),
        throwsA(
          isA<AccountAuthProviderFailure>()
              .having((f) => f.code, 'code', 'AGY_ACCOUNT_NOT_ELIGIBLE')
              .having((f) => f.actionUrl, 'actionUrl', verifyUrl)
              .having(
                (f) => f.message,
                'message',
                allOf(
                  contains('no habilita Antigravity'),
                  contains('navegador que prefieras'),
                  isNot(contains('Abrimos')),
                  isNot(contains('[')),
                ),
              ),
        ),
      );
    },
  );

  test('names the reason agy gave when the login process fails', () async {
    final handle = _FakeAgyProcessHandle();
    final client = AgyAuthLoginClient(
      processStarter: (_) async {
        handle.emitStdout(
          '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
        );
        return handle;
      },
    );

    final session = await client.start(profile);
    handle.emitStdout('\x1b[31mError: login failed: invalid_grant\x1b[0m\n');
    await Future<void>.delayed(Duration.zero);
    handle.complete(1);

    await expectLater(
      session.waitForCompletion(),
      throwsA(
        isA<AgyAuthLoginFailure>()
            .having((failure) => failure.code, 'code', 'DEVICE_AUTH_FAILED')
            .having(
              (failure) => failure.message,
              'message',
              'Antigravity CLI no pudo completar el acceso: '
                  'login failed: invalid_grant.',
            ),
      ),
    );
  });

  test(
    'gateway turns provider failures into user-facing account failures',
    () async {
      final handle = _FakeAgyProcessHandle();
      final gateway = AgyAccountDeviceAuthGateway(
        AgyAuthLoginClient(
          processStarter: (_) async {
            handle.emitStdout(
              '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
            );
            return handle;
          },
        ),
      );

      final session = await gateway.start(profile);
      handle.emitStdout('Error: login failed: invalid_grant\n');
      await Future<void>.delayed(Duration.zero);
      handle.complete(1);

      await expectLater(
        session.waitForCompletion(),
        throwsA(
          isA<AccountAuthProviderFailure>().having(
            (failure) => failure.code,
            'code',
            'DEVICE_AUTH_FAILED',
          ),
        ),
      );
    },
  );

  test('rejects empty pasted code and cancels process cleanly', () async {
    final handle = _FakeAgyProcessHandle();
    final client = AgyAuthLoginClient(
      isWindows: false,
      processStarter: (_) async {
        handle.emitStdout(
          '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
        );
        return handle;
      },
    );

    final session = await client.start(profile);
    await expectLater(
      session.submitCode('   '),
      throwsA(
        isA<AgyAuthLoginFailure>().having(
          (failure) => failure.code,
          'code',
          'EMPTY_AUTH_CODE',
        ),
      ),
    );

    final completion = session.waitForCompletion();
    await session.cancel();
    handle.complete(130);
    expect(await completion, isFalse);
  });

  test(
    'gateway exposes opensBrowserItself as false so Nini Hub opens Google OAuth URL',
    () async {
      final handle = _FakeAgyProcessHandle();
      final gateway = AgyAccountDeviceAuthGateway(
        AgyAuthLoginClient(
          processStarter: (_) async {
            handle.emitStdout(
              '  https://accounts.google.com/o/oauth2/auth?client_id=test\n',
            );
            return handle;
          },
          processRunner: (_) async => const AgyProcessOutput(
            0,
            '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}',
          ),
        ),
      );

      final session = await gateway.start(profile);
      expect(session, isA<AccountAuthorizationCodeSession>());
      final codeSession = session as AccountAuthorizationCodeSession;
      expect(codeSession.opensBrowserItself, isFalse);
      await codeSession.submitAuthorizationCode('4/0Code');
      expect(handle.writtenLines, ['4/0Code']);
      handle.complete(0);
      expect(await codeSession.waitForCompletion(), isTrue);
    },
  );
}

final class _FakeAgyProcessHandle implements AgyProcessHandle {
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exitCode = Completer<int>();
  final writtenLines = <String>[];
  bool stdinClosed = false;

  void emitStdout(String text) => _stdout.add(utf8.encode(text));

  void complete(int code) {
    if (!_exitCode.isCompleted) _exitCode.complete(code);
  }

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  int get pid => 1234;

  @override
  void writeLine(String value) => writtenLines.add(value);

  @override
  Future<void> closeStdin() async {
    stdinClosed = true;
  }

  @override
  bool kill(ProcessSignal signal) {
    complete(143);
    return true;
  }
}
