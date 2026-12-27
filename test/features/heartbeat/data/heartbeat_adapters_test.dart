import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/providers/codex/codex_app_server_models.dart';
import 'package:nini_hub/features/heartbeat/data/codex_heartbeat_quota_probe.dart';
import 'package:nini_hub/features/heartbeat/data/dart_heartbeat_runtime.dart';
import 'package:nini_hub/features/heartbeat/data/process_heartbeat_activity_recorder.dart';
import 'package:nini_hub/features/heartbeat/data/process_heartbeat_command_gateway.dart';
import 'package:nini_hub/features/heartbeat/domain/heartbeat.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/providers/codex/codex_app_server_client.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'managed command uses Nini Agents with the safe process contract',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database);
      final gateway = ProcessHeartbeatCommandGateway(
        runner,
        temporaryDirectory: () => '/safe/temp',
      );

      final profile = _profile();
      final result = await gateway.execute(
        profile: profile,
        prompt: 'heartbeat prompt',
      );

      expect(result.succeeded, isTrue);
      expect(runner.calls, hasLength(1));
      final call = runner.calls.single;
      expect(call.executable, 'nini-agents');
      expect(call.arguments, [
        'exec',
        'codex/primary',
        '--',
        'exec',
        '--model',
        'gpt-6-luna',
        '--ephemeral',
        '--ignore-user-config',
        '--ignore-rules',
        '--skip-git-repo-check',
        '--sandbox',
        'read-only',
        '--color',
        'never',
        '-C',
        '/safe/temp',
        '-c',
        'model_reasoning_effort="low"',
        'heartbeat prompt',
      ]);
      expect(call.summary, 'Iniciar ventana de Primary');
      expect(call.profileId, 'primary');
      expect(call.workingDirectory, '/safe/temp');
      expect(call.environment, {
        'MULTICLI_HOME': p.dirname(
          p.dirname(p.normalize(p.absolute(profile.profileHome))),
        ),
        'NO_COLOR': '1',
      });
      expect(call.timeout, const Duration(seconds: 90));
      expect(call.stdinText, isNull);
      expect(call.recordActivity, isTrue);
    },
  );

  test(
    'uses a restricted claude-cli invocation with haiku and no fallback',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database);
      final command = ProcessHeartbeatCommandGateway(runner);
      final profile = _profile(
        toolKey: 'claude-cli',
        profileHome: '/profiles/claude-cli/primary',
      );
      final result = await command.execute(profile: profile, prompt: 'ping');
      expect(result.succeeded, isTrue);
      final call = runner.calls.single;
      expect(call.executable, 'nini-agents');
      expect(call.arguments.take(5), [
        'exec',
        'claude-cli/primary',
        '--',
        '--model',
        'haiku',
      ]);
      expect(call.arguments.sublist(call.arguments.length - 2), ['-p', 'ping']);
      expect(call.arguments, isNot(contains('bypassPermissions')));
      expect(call.arguments, isNot(contains('--dangerously-skip-permissions')));
      expect(
        call.arguments,
        containsAllInOrder(['--strict-mcp-config', '--tools', '']),
      );
      runner.result = _processResult(stdout: 'Unavailable');
      expect(
        (await command.execute(profile: profile, prompt: 'ping')).succeeded,
        isFalse,
      );
      expect(runner.calls, hasLength(2));
    },
  );

  test('a one-year token heartbeat saves the limits of its answer', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final root = Directory.systemTemp.createTempSync('nini-hub-heartbeat-');
    addTearDown(() => root.deleteSync(recursive: true));
    final home = p.join(root.path, 'claude-cli', 'primary');
    Directory(p.join(home, '.runtime')).createSync(recursive: true);
    File(p.join(home, '.oauth-token')).writeAsStringSync('secret-year');
    final runner = _RecordingProcessRunner(database)
      ..result = _processResult(
        stdout:
            '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":'
            '{"five_hour":{"utilization":0.07,"resetsAt":1798073400},'
            '"seven_day":{"utilization":0.34,"resetsAt":1798138800}}}}\n'
            '{"type":"result","is_error":false,"result":"OK"}\n',
      );
    final result = await ProcessHeartbeatCommandGateway(runner).execute(
      profile: _profile(toolKey: 'claude-cli', profileHome: home),
      prompt: 'ping',
    );
    expect(result.succeeded, isTrue);
    expect(
      runner.calls.single.arguments,
      containsAllInOrder(['--output-format', 'stream-json', '-p', 'ping']),
    );
    final saved = File(
      p.join(home, '.runtime', 'status-line-usage.json'),
    ).readAsStringSync();
    expect(saved, contains('"used_percentage":7'));
    expect(saved, contains('"resets_at":1798138800'));
  });

  test('requested Claude limits are saved even from a failed answer', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final root = Directory.systemTemp.createTempSync('nini-hub-heartbeat-');
    addTearDown(() => root.deleteSync(recursive: true));
    final home = p.join(root.path, 'claude-cli', 'primary');
    Directory(p.join(home, '.runtime')).createSync(recursive: true);
    final runner = _RecordingProcessRunner(database)
      ..queuedResults.addAll([
        _processResult(
          exitCode: 1,
          stdout:
              '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":'
              '{"five_hour":{"utilization":1,"resetsAt":1798073400}}}}\n'
              '{"type":"result","is_error":true,"result":"limit"}\n',
        ),
        _processResult(stdout: '{"type":"result","result":"OK"}\n'),
      ]);
    final gateway = ProcessHeartbeatCommandGateway(runner);
    final profile = _profile(toolKey: 'claude-cli', profileHome: home);

    expect(await gateway.requestClaudeLimits(profile), isNull);
    final saved = File(p.join(home, '.runtime', 'status-line-usage.json'));
    expect(saved.readAsStringSync(), contains('"used_percentage":100'));
    expect(runner.calls.single.executable, 'nini-agents');
    expect(
      runner.calls.single.arguments,
      containsAllInOrder(['exec', 'claude-cli/primary', '--', '--tools', '']),
    );

    expect(
      await gateway.requestClaudeLimits(profile),
      'Claude no informó los límites',
    );
    runner.error = StateError('missing');
    expect(
      await gateway.requestClaudeLimits(profile),
      'no se pudo ejecutar Claude Code',
    );
  });

  test(
    'uses restricted agy-cli JSON invocation and cleans up its conversation',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database)
        ..queuedResults.addAll([
          _processResult(
            stdout:
                '{"conversation_id":"055a398f-db14-4c5f-abbb-1bf03f8120a7",'
                '"status":"SUCCESS","response":"OK\\n"}',
          ),
          _processResult(stdout: 'Deleted 1 conversation(s).'),
        ]);
      final command = ProcessHeartbeatCommandGateway(
        runner,
        temporaryDirectory: () => '/safe/temp',
      );
      final profile = _profile(
        toolKey: 'agy-cli',
        profileHome: '/profiles/agy-cli/primary',
      );

      final result = await command.execute(profile: profile, prompt: 'ping');
      expect(result.succeeded, isTrue);
      expect(runner.calls, hasLength(2));

      final heartbeatCall = runner.calls[0];
      expect(heartbeatCall.executable, 'nini-agents');
      expect(heartbeatCall.arguments.take(6), [
        'exec',
        'agy-cli/primary',
        '--',
        '--no-server',
        '--model',
        'gemini-4-hydrogen-low',
      ]);
      expect(
        heartbeatCall.arguments,
        containsAllInOrder(['--output-format', 'json']),
      );
      expect(
        heartbeatCall.arguments.sublist(heartbeatCall.arguments.length - 2),
        ['-p', 'ping'],
      );
      expect(heartbeatCall.arguments, isNot(contains('bypassPermissions')));
      expect(
        heartbeatCall.arguments,
        isNot(contains('--dangerously-skip-permissions')),
      );
      expect(heartbeatCall.arguments.join(' '), contains('mcp(*)'));
      expect(heartbeatCall.recordActivity, isTrue);

      final cleanupCall = runner.calls[1];
      expect(cleanupCall.executable, 'nini-agents');
      expect(cleanupCall.arguments, [
        'exec',
        'agy-cli/primary',
        '--',
        'conversations',
        'clean',
        '--yes',
        '055a398f-db14-4c5f-abbb-1bf03f8120a7',
      ]);
      expect(cleanupCall.workingDirectory, '/safe/temp');
      expect(cleanupCall.timeout, const Duration(seconds: 15));
      expect(cleanupCall.recordActivity, isFalse);
    },
  );

  test(
    'cleans up agy-cli conversation on failed response and ignores cleanup errors',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database)
        ..queuedResults.addAll([
          _processResult(
            stdout:
                '{"conversation_id":"6034ef41-ec7a-4d31-b366-c8df42fdb233",'
                '"status":"ERROR","error":"access_token=secret-value"}',
          ),
          _processResult(stdout: ''),
          _processResult(
            stdout:
                '{"conversation_id":"6034ef41-ec7a-4d31-b366-c8df42fdb233",'
                '"status":"SUCCESS","response":"OK"}',
          ),
        ])
        ..queuedErrors.addAll([
          null,
          null,
          null,
          StateError('clean failed'),
          StateError('clean failed'),
        ]);
      final command = ProcessHeartbeatCommandGateway(
        runner,
        agyCleanupRetryDelay: Duration.zero,
      );
      final profile = _profile(
        toolKey: 'agy-cli',
        profileHome: '/profiles/agy-cli/primary',
      );

      final failed = await command.execute(profile: profile, prompt: 'ping');
      expect(failed.succeeded, isFalse);
      expect(failed.failureMessage, 'access_token= [REDACTADO]');
      expect(runner.calls, hasLength(2));
      expect(
        runner.calls[1].arguments.last,
        '6034ef41-ec7a-4d31-b366-c8df42fdb233',
      );
      expect(await database.select(database.commandLogs).get(), isEmpty);

      final succeededDespiteCleanupError = await command.execute(
        profile: profile,
        prompt: 'ping',
      );
      expect(succeededDespiteCleanupError.succeeded, isTrue);
      expect(runner.calls, hasLength(5));
      expect(
        runner.calls[3].arguments.last,
        '6034ef41-ec7a-4d31-b366-c8df42fdb233',
      );
      expect(
        runner.calls[4].arguments.last,
        '6034ef41-ec7a-4d31-b366-c8df42fdb233',
      );
      final logs = await database.select(database.commandLogs).get();
      expect(logs, hasLength(1));
      expect(logs.single.status, 'error');
      expect(logs.single.command, 'agy conversations clean --yes');
      expect(logs.single.output, contains('clean failed'));
    },
  );

  test(
    'uses and removes an isolated temporary directory for agy-cli by default',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database)
        ..queuedResults.addAll([
          _processResult(
            stdout:
                '{"conversation_id":"11111111-2222-3333-4444-555555555555",'
                '"status":"SUCCESS","response":"OK"}',
          ),
          _processResult(stdout: 'Deleted 1 conversation(s).'),
        ]);
      final command = ProcessHeartbeatCommandGateway(
        runner,
        agyCleanupRetryDelay: Duration.zero,
      );
      final profile = _profile(
        toolKey: 'agy-cli',
        profileHome: '/profiles/agy-cli/primary',
      );

      final result = await command.execute(profile: profile, prompt: 'ping');
      expect(result.succeeded, isTrue);
      final workingDirectory = runner.calls[0].workingDirectory!;
      expect(workingDirectory, isNot(Directory.systemTemp.path));
      expect(runner.calls[1].workingDirectory, workingDirectory);
      expect(Directory(workingDirectory).existsSync(), isFalse);
    },
  );

  test(
    'retries agy-cli cleanup when skipped or failed and logs persistent failure',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database)
        ..queuedResults.addAll([
          _processResult(
            stdout:
                '{"conversation_id":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",'
                '"status":"SUCCESS","response":"OK"}',
          ),
          _processResult(stdout: 'Skipped 1 active conversation(s).'),
          _processResult(stdout: 'Deleted 1 conversation(s).'),
          _processResult(
            stdout:
                '{"conversation_id":"bbbbbbbb-cccc-dddd-eeee-ffffffffffff",'
                '"status":"SUCCESS","response":"OK"}',
          ),
          _processResult(exitCode: 1, stderr: 'api_key=super-secret'),
          _processResult(exitCode: 1, stderr: 'api_key=super-secret'),
        ]);
      final command = ProcessHeartbeatCommandGateway(
        runner,
        temporaryDirectory: () => '/safe/temp',
        agyCleanupRetryDelay: Duration.zero,
      );
      final profile = _profile(
        toolKey: 'agy-cli',
        profileHome: '/profiles/agy-cli/primary',
      );

      final recovered = await command.execute(profile: profile, prompt: 'ping');
      expect(recovered.succeeded, isTrue);
      expect(runner.calls, hasLength(3));
      expect(await database.select(database.commandLogs).get(), isEmpty);

      final persistentFailure = await command.execute(
        profile: profile,
        prompt: 'ping',
      );
      expect(persistentFailure.succeeded, isTrue);
      expect(runner.calls, hasLength(6));
      final logs = await database.select(database.commandLogs).get();
      expect(logs, hasLength(1));
      expect(logs.single.status, 'error');
      expect(logs.single.output, contains('código 1'));
      expect(logs.single.output, contains('api_key= [REDACTADO]'));
      expect(logs.single.output, isNot(contains('super-secret')));
    },
  );

  test('parses noisy agy-cli stdout and cleans up its conversation', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final runner = _RecordingProcessRunner(database)
      ..queuedResults.addAll([
        _processResult(
          stdout:
              'log: {"noise":true}\n'
              '{"conversation_id":"cccccccc-dddd-eeee-ffff-000000000000",'
              '"status":"SUCCESS","response":"OK"}\n',
        ),
        _processResult(stdout: 'Deleted 1 conversation(s).'),
      ]);
    final command = ProcessHeartbeatCommandGateway(
      runner,
      temporaryDirectory: () => '/safe/temp',
      agyCleanupRetryDelay: Duration.zero,
    );
    final profile = _profile(
      toolKey: 'agy-cli',
      profileHome: '/profiles/agy-cli/primary',
    );

    final result = await command.execute(profile: profile, prompt: 'ping');
    expect(result.succeeded, isTrue);
    expect(runner.calls, hasLength(2));
    expect(
      runner.calls[1].arguments.last,
      'cccccccc-dddd-eeee-ffff-000000000000',
    );
    expect(await database.select(database.commandLogs).get(), isEmpty);
  });

  test(
    'logs agy-cli cleanup failure on timeout without conversation_id',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final runner = _RecordingProcessRunner(database)
        ..result = SafeProcessResult(
          exitCode: 124,
          stdout: '',
          stderr: '',
          startedAt: DateTime.utc(2026, 8, 23, 10),
          completedAt: DateTime.utc(2026, 8, 23, 10, 1, 30),
          timedOut: true,
        );
      final command = ProcessHeartbeatCommandGateway(
        runner,
        temporaryDirectory: () => '/safe/temp',
        agyCleanupRetryDelay: Duration.zero,
      );
      final profile = _profile(
        toolKey: 'agy-cli',
        profileHome: '/profiles/agy-cli/primary',
      );

      final result = await command.execute(profile: profile, prompt: 'ping');
      expect(result.succeeded, isFalse);
      expect(result.failureMessage, contains('excedió el tiempo de espera'));
      expect(runner.calls, hasLength(1));
      final logs = await database.select(database.commandLogs).get();
      expect(logs, hasLength(1));
      expect(logs.single.status, 'error');
      expect(logs.single.output, contains('conversation_id'));
    },
  );

  test('skips agy-cli cleanup when conversation_id is invalid', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final runner = _RecordingProcessRunner(database)
      ..result = _processResult(
        stdout:
            '{"conversation_id":"--older-than 1s","status":"SUCCESS","response":"OK"}',
      );
    final command = ProcessHeartbeatCommandGateway(runner);
    final profile = _profile(
      toolKey: 'agy-cli',
      profileHome: '/profiles/agy-cli/primary',
    );

    final result = await command.execute(profile: profile, prompt: 'ping');
    expect(result.succeeded, isTrue);
    expect(runner.calls, hasLength(1));
    final logs = await database.select(database.commandLogs).get();
    expect(logs, hasLength(1));
    expect(logs.single.status, 'error');
    expect(logs.single.output, contains('conversation_id'));
  });

  test('principal command stays on native Codex with CODEX_HOME', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final runner = _RecordingProcessRunner(database);
    final gateway = ProcessHeartbeatCommandGateway(
      runner,
      temporaryDirectory: () => '/safe/temp',
    );
    final profile = _profile(
      source: ProfileSource.defaultProfile,
      profileHome: '/profiles/.codex',
    );

    final result = await gateway.execute(profile: profile, prompt: 'prompt');

    expect(result.succeeded, isTrue);
    final call = runner.calls.single;
    expect(call.executable, 'codex');
    expect(call.arguments.first, 'exec');
    expect(call.arguments, containsAllInOrder(['--model', 'gpt-6-luna']));
    expect(call.environment, {
      'CODEX_HOME': p.normalize(p.absolute(profile.profileHome)),
      'NO_COLOR': '1',
    });
  });

  test('managed command rejects a profile home for another tool', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final runner = _RecordingProcessRunner(database);
    final gateway = ProcessHeartbeatCommandGateway(
      runner,
      temporaryDirectory: () => '/safe/temp',
    );

    final result = await gateway.execute(
      profile: _profile(profileHome: '/profiles/not-codex/primary'),
      prompt: 'prompt',
    );

    expect(result.succeeded, isFalse);
    expect(result.failureMessage, contains('no coincide con su herramienta'));
    expect(runner.calls, isEmpty);
  });

  test('command gateway translates and redacts process failures', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final runner = _RecordingProcessRunner(database);
    final gateway = ProcessHeartbeatCommandGateway(
      runner,
      temporaryDirectory: () => '/safe/temp',
    );
    runner.result = _processResult(
      exitCode: 7,
      stderr: 'access_token=secret-value',
    );

    final failed = await gateway.execute(profile: _profile(), prompt: 'prompt');
    expect(failed.succeeded, isFalse);
    expect(failed.failureMessage, 'access_token= [REDACTADO]');

    runner.error = StateError('api_key=another-secret');
    final thrown = await gateway.execute(profile: _profile(), prompt: 'prompt');
    expect(thrown.succeeded, isFalse);
    expect(thrown.failureMessage, contains('api_key= [REDACTADO]'));
  });

  test('quota probe fixes 30 seconds and maps the profile response', () async {
    final client = _RecordingCodexClient(
      CodexRefreshResult(
        state: UsageCheckState.partial,
        startedAt: DateTime.utc(2026, 8, 23, 10),
        completedAt: DateTime.utc(2026, 8, 23, 10, 0, 1),
        accountEmail: 'owner@example.com',
      ),
    );
    Duration? requestedTimeout;
    final probe = CodexHeartbeatQuotaProbe(
      clientFactory: (timeout) {
        requestedTimeout = timeout;
        return client;
      },
    );

    final snapshot = await probe.probe(_profile());

    expect(requestedTimeout, const Duration(seconds: 30));
    expect(client.profileHomes, ['/profiles/codex/primary']);
    expect(snapshot.status, UsageRefreshStatus.partial);
    expect(snapshot.accountEmail, 'owner@example.com');
  });

  test('activity recorder preserves fields, statuses and redaction', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final recorder = ProcessHeartbeatActivityRecorder(ProcessRunner(database));

    await recorder.record(
      profile: _profile(),
      kind: HeartbeatActivityKind.verified,
      message: 'confirmado',
    );
    await recorder.record(
      profile: _profile(),
      kind: HeartbeatActivityKind.unverified,
      message: 'sin confirmar',
    );
    await recorder.record(
      profile: _profile(),
      kind: HeartbeatActivityKind.probeFailure,
      message: 'api_key=private-value',
    );

    final logs = await database.select(database.commandLogs).get();
    expect(logs, hasLength(3));
    expect(logs[0].summary, 'Verificar ventana de Primary');
    expect(logs[0].status, 'success');
    expect(logs[0].output, 'confirmado');
    expect(logs[1].summary, 'Verificar ventana de Primary');
    expect(logs[1].status, 'error');
    expect(logs[1].output, 'sin confirmar');
    expect(logs[2].summary, 'Revisar ventana de Primary');
    expect(logs[2].status, 'error');
    expect(logs[2].output, 'api_key= [REDACTADO] Reintento con backoff.');
    expect(logs.map((log) => log.command).toSet(), {
      'codex app-server account/rateLimits/read',
    });
    expect(logs.map((log) => log.profileId).toSet(), {'primary'});
  });

  test('runtime adapters expose UTC time and a Dart delay', () async {
    expect(const SystemHeartbeatClock().nowUtc().isUtc, isTrue);
    await const DartHeartbeatDelay().wait(Duration.zero);
  });
}

final class _RecordingProcessRunner extends ProcessRunner {
  _RecordingProcessRunner(super.database);

  final List<_ProcessCall> calls = [];
  final List<SafeProcessResult> queuedResults = [];
  final List<Object?> queuedErrors = [];
  SafeProcessResult result = _processResult();
  Object? error;

  @override
  Future<SafeProcessResult> run({
    required String executable,
    required List<String> arguments,
    required String summary,
    String? profileId,
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    Duration timeout = const Duration(seconds: 30),
    bool recordActivity = true,
  }) async {
    calls.add(
      _ProcessCall(
        executable: executable,
        arguments: List.unmodifiable(arguments),
        summary: summary,
        profileId: profileId,
        workingDirectory: workingDirectory,
        environment: environment == null ? null : Map.unmodifiable(environment),
        stdinText: stdinText,
        timeout: timeout,
        recordActivity: recordActivity,
      ),
    );
    final queuedError = queuedErrors.isNotEmpty
        ? queuedErrors.removeAt(0)
        : null;
    final currentError = queuedError ?? error;
    if (currentError != null) throw currentError;
    if (queuedResults.isNotEmpty) return queuedResults.removeAt(0);
    return result;
  }
}

final class _ProcessCall {
  const _ProcessCall({
    required this.executable,
    required this.arguments,
    required this.summary,
    required this.profileId,
    required this.workingDirectory,
    required this.environment,
    required this.stdinText,
    required this.timeout,
    required this.recordActivity,
  });

  final String executable;
  final List<String> arguments;
  final String summary;
  final String? profileId;
  final String? workingDirectory;
  final Map<String, String>? environment;
  final String? stdinText;
  final Duration timeout;
  final bool recordActivity;
}

final class _RecordingCodexClient extends CodexAppServerClient {
  _RecordingCodexClient(this.result);

  final CodexRefreshResult result;
  final List<String> profileHomes = [];

  @override
  Future<CodexRefreshResult> refresh(Profile profile) async {
    profileHomes.add(profile.profileHome);
    return result;
  }
}

SafeProcessResult _processResult({
  int exitCode = 0,
  String stdout = 'OK',
  String stderr = '',
}) => SafeProcessResult(
  exitCode: exitCode,
  stdout: stdout,
  stderr: stderr,
  startedAt: DateTime.utc(2026, 8, 23, 10),
  completedAt: DateTime.utc(2026, 8, 23, 10, 0, 1),
);

Profile _profile({
  String toolKey = 'codex',
  ProfileSource source = ProfileSource.multiCli,
  String profileHome = '/profiles/codex/primary',
}) => Profile(
  id: 'primary',
  toolKey: toolKey,
  profileName: 'primary',
  displayName: 'Primary',
  profileHome: profileHome,
  source: source,
  kind: source == ProfileSource.defaultProfile
      ? ProfileKind.base
      : ProfileKind.shared,
  hasAuthFile: true,
  isAvailable: true,
  isFavorite: false,
);
