import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/settings/data/nini_agents_mcp_sync_gateway.dart';
import 'package:nini_hub/features/settings/domain/mcp_sync_gateway.dart';

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  test('invokes nini-agents mcp sync with resolved MULTICLI_HOME', () async {
    final runner = _StubProcessRunner(database, exitCode: 0);
    final gateway = NiniAgentsMcpSyncGateway(
      runner: runner,
      resolveProfilesRoot: () async => '/resolved/MultiCliProfiles',
      userHome: '/home/tester',
    );

    await gateway.sync();

    expect(runner.executable, 'nini-agents');
    expect(runner.arguments, ['mcp', 'sync']);
    expect(runner.environment, {'MULTICLI_HOME': '/resolved/MultiCliProfiles'});
  });

  test('expands tilde override and forwards --global-only', () async {
    final runner = _StubProcessRunner(database, exitCode: 0);
    final gateway = NiniAgentsMcpSyncGateway(
      runner: runner,
      resolveProfilesRoot: () async => '/unused',
      userHome: '/home/tester',
    );

    await gateway.sync(profilesRoot: '~/CustomProfiles', globalOnly: true);

    expect(runner.arguments, ['mcp', 'sync', '--global-only']);
    expect(runner.environment, {
      'MULTICLI_HOME': '/home/tester/CustomProfiles',
    });
  });

  test(
    'throws McpSyncFailure when command exits non-zero or times out',
    () async {
      final failedRunner = _StubProcessRunner(database, exitCode: 1);
      final gateway = NiniAgentsMcpSyncGateway(
        runner: failedRunner,
        resolveProfilesRoot: () async => '/resolved/MultiCliProfiles',
      );

      await expectLater(gateway.sync(), throwsA(isA<McpSyncFailure>()));

      final timedOutRunner = _StubProcessRunner(
        database,
        exitCode: 0,
        timedOut: true,
      );
      final timedOutGateway = NiniAgentsMcpSyncGateway(
        runner: timedOutRunner,
        resolveProfilesRoot: () async => '/resolved/MultiCliProfiles',
      );

      await expectLater(timedOutGateway.sync(), throwsA(isA<McpSyncFailure>()));
    },
  );
}

final class _StubProcessRunner extends ProcessRunner {
  _StubProcessRunner(
    super.database, {
    required this.exitCode,
    this.timedOut = false,
  });

  final int exitCode;
  final bool timedOut;
  String? executable;
  List<String>? arguments;
  Map<String, String>? environment;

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
    this.executable = executable;
    this.arguments = List.unmodifiable(arguments);
    this.environment = environment == null
        ? null
        : Map.unmodifiable(environment);
    final now = DateTime.now().toUtc();
    return SafeProcessResult(
      exitCode: exitCode,
      stdout: '',
      stderr: '',
      startedAt: now,
      completedAt: now,
      timedOut: timedOut,
    );
  }
}
