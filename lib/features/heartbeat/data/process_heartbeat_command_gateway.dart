import 'dart:convert';
import 'dart:io';

import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/heartbeat/domain/heartbeat.dart';
import 'package:nini_hub/features/heartbeat/domain/heartbeat_ports.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/providers/claude/claude_reported_usage.dart';
import 'package:path/path.dart' as p;

typedef HeartbeatTemporaryDirectory = String Function();

final class ProcessHeartbeatCommandGateway implements HeartbeatCommandGateway {
  ProcessHeartbeatCommandGateway(
    this.runner, {
    this.temporaryDirectory,
    this.agyCleanupRetryDelay = const Duration(milliseconds: 500),
  });

  static const _agyCleanupTimeout = Duration(seconds: 15);
  static final _safeConversationIdPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._-]{5,127}$',
  );
  static final _cleanupSkippedPattern = RegExp(
    r'\b(?:skip(?:ped|ping)|deleted\s+0)\b',
    caseSensitive: false,
  );

  final ProcessRunner runner;
  final HeartbeatTemporaryDirectory? temporaryDirectory;
  final Duration agyCleanupRetryDelay;

  @override
  Future<HeartbeatCommandResult> execute({
    required Profile profile,
    required String prompt,
  }) async {
    Directory? ephemeralDirectory;
    final String workingDirectory;
    final configuredTemporaryDirectory = temporaryDirectory;
    if (configuredTemporaryDirectory != null) {
      workingDirectory = configuredTemporaryDirectory();
    } else if (profile.toolKey == 'agy-cli') {
      ephemeralDirectory = await Directory.systemTemp.createTemp(
        'nini-hub-heartbeat-',
      );
      workingDirectory = ephemeralDirectory.path;
    } else {
      workingDirectory = Directory.systemTemp.path;
    }
    try {
      final provider = profileProvider(profile.toolKey);
      final model = provider.heartbeatModel;
      if (model == null ||
          (profile.source == ProfileSource.defaultProfile &&
              profile.toolKey != 'codex')) {
        return const HeartbeatCommandResult.failure(
          'Perfil no compatible con heartbeat.',
        );
      }
      // With a one-year token the answer is the only source of the limits.
      final reportsUsage =
          profile.toolKey == 'claude-cli' &&
          ClaudeReportedUsage.usesLongLivedToken(profile);
      final childArguments = switch (profile.toolKey) {
        'claude-cli' => _claudeArguments(
          model: model,
          prompt: prompt,
          reportsUsage: reportsUsage,
        ),
        'agy-cli' => [
          '--no-server',
          '--model',
          model,
          '--disable-slash-commands',
          '--output-format',
          'json',
          '--settings',
          '{"permissions":{"deny":["read_file(*)","write_file(*)","read_url(*)","execute_url(*)","command(*)","unsandboxed(*)","mcp(*)"]}}',
          '-p',
          prompt,
        ],
        'codex' => [
          'exec',
          '--model',
          model,
          '--ephemeral',
          '--ignore-user-config',
          '--ignore-rules',
          '--skip-git-repo-check',
          '--sandbox',
          'read-only',
          '--color',
          'never',
          '-C',
          workingDirectory,
          '-c',
          'model_reasoning_effort="low"',
          prompt,
        ],
        _ => throw StateError('Herramienta no compatible con heartbeat.'),
      };
      final launch = _buildLaunch(profile, childArguments);
      final result = await runner.run(
        executable: launch.executable,
        arguments: launch.arguments,
        summary: 'Iniciar ventana de ${profile.displayName}',
        profileId: profile.id,
        workingDirectory: workingDirectory,
        environment: launch.environment,
        timeout: const Duration(seconds: 90),
      );
      if (profile.toolKey == 'agy-cli') {
        return await _handleAgyResult(
          profile: profile,
          provider: provider,
          result: result,
          temporaryDirectory: workingDirectory,
        );
      }
      var answer = result.stdout;
      if (reportsUsage) {
        ClaudeReportedUsage.saveFromStream(
          profile,
          result.stdout,
          DateTime.now(),
        );
        answer = ClaudeReportedUsage.resultText(result.stdout) ?? '';
      }
      if (result.succeeded && answer.trim() != 'OK') {
        return HeartbeatCommandResult.failure(
          '${provider.productName} no devolvió la confirmación esperada del heartbeat.',
        );
      }
      if (result.succeeded) {
        return const HeartbeatCommandResult.success();
      }
      final stderr = result.stderr.trim();
      return HeartbeatCommandResult.failure(
        stderr.isEmpty
            ? '${provider.productName} terminó con código ${result.exitCode}.'
            : ProcessRunner.sanitizeOutput(stderr),
      );
    } catch (error) {
      return HeartbeatCommandResult.failure(
        ProcessRunner.sanitizeOutput(error.toString()),
      );
    } finally {
      if (ephemeralDirectory != null) {
        try {
          await ephemeralDirectory.delete(recursive: true);
        } catch (_) {
          // Best-effort cleanup of the ephemeral working directory.
        }
      }
    }
  }

  /// Sends one minimal prompt to a Claude profile on a one-year token, only to
  /// save the limits that come with the answer.
  ///
  /// Returns null when they were saved, or a short sanitized reason.
  Future<String?> requestClaudeLimits(Profile profile) async {
    try {
      final model = profileProvider(profile.toolKey).heartbeatModel;
      if (profile.toolKey != 'claude-cli' ||
          model == null ||
          profile.source == ProfileSource.defaultProfile) {
        return 'perfil no compatible';
      }
      final launch = _buildLaunch(
        profile,
        _claudeArguments(
          model: model,
          prompt: 'Responde exactamente OK.',
          reportsUsage: true,
        ),
      );
      final result = await runner.run(
        executable: launch.executable,
        arguments: launch.arguments,
        summary: 'Consultar límites de ${profile.displayName}',
        profileId: profile.id,
        workingDirectory:
            temporaryDirectory?.call() ?? Directory.systemTemp.path,
        environment: launch.environment,
        timeout: const Duration(seconds: 60),
      );
      // An exhausted account answers with an error that still has its limits.
      if (ClaudeReportedUsage.saveFromStream(
        profile,
        result.stdout,
        DateTime.now(),
      )) {
        return null;
      }
      if (result.timedOut) return 'Claude no respondió a tiempo';
      if (!result.succeeded) {
        return 'Claude Code terminó con código ${result.exitCode}';
      }
      return 'Claude no informó los límites';
    } catch (_) {
      // Activity keeps the diagnostic of the process.
      return 'no se pudo ejecutar Claude Code';
    }
  }

  static List<String> _claudeArguments({
    required String model,
    required String prompt,
    required bool reportsUsage,
  }) => [
    '--model',
    model,
    '--no-session-persistence',
    '--strict-mcp-config',
    '--tools',
    '',
    '--disable-slash-commands',
    '--permission-mode',
    'dontAsk',
    if (reportsUsage) ...['--output-format', 'stream-json', '--verbose'],
    '-p',
    prompt,
  ];

  Future<HeartbeatCommandResult> _handleAgyResult({
    required Profile profile,
    required ProfileProvider provider,
    required SafeProcessResult result,
    required String temporaryDirectory,
  }) async {
    final parsed = _extractAgyOutput(result.stdout);
    final payload = parsed.payload;
    final conversationId = parsed.conversationId;
    if (conversationId != null) {
      await _cleanupAgyConversation(
        profile: profile,
        conversationId: conversationId,
        temporaryDirectory: temporaryDirectory,
      );
    } else {
      await _recordAgyCleanupFailure(
        profile: profile,
        message: result.timedOut
            ? 'No se pudo limpiar la conversación de heartbeat porque Antigravity CLI excedió el tiempo de espera antes de informar conversation_id.'
            : 'No se pudo limpiar la conversación de heartbeat porque Antigravity CLI no devolvió un conversation_id válido.',
      );
    }

    final payloadError = _nonEmptyString(payload?['error']);
    if (!result.succeeded) {
      if (result.timedOut) {
        return HeartbeatCommandResult.failure(
          '${provider.productName} excedió el tiempo de espera del heartbeat.',
        );
      }
      final stderr = result.stderr.trim();
      if (stderr.isNotEmpty) {
        return HeartbeatCommandResult.failure(
          ProcessRunner.sanitizeOutput(stderr),
        );
      }
      if (payloadError != null) {
        return HeartbeatCommandResult.failure(
          ProcessRunner.sanitizeOutput(payloadError),
        );
      }
      return HeartbeatCommandResult.failure(
        '${provider.productName} terminó con código ${result.exitCode}.',
      );
    }

    final status = _nonEmptyString(payload?['status']);
    final response = payload?['response'];
    if (status == 'SUCCESS' && response is String && response.trim() == 'OK') {
      return const HeartbeatCommandResult.success();
    }
    if (status != null && status != 'SUCCESS' && payloadError != null) {
      return HeartbeatCommandResult.failure(
        ProcessRunner.sanitizeOutput(payloadError),
      );
    }
    return HeartbeatCommandResult.failure(
      '${provider.productName} no devolvió la confirmación esperada del heartbeat.',
    );
  }

  Future<void> _cleanupAgyConversation({
    required Profile profile,
    required String conversationId,
    required String temporaryDirectory,
  }) async {
    String? lastFailure;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0 && agyCleanupRetryDelay > Duration.zero) {
        await Future<void>.delayed(agyCleanupRetryDelay);
      }
      try {
        final cleanupLaunch = _buildLaunch(profile, [
          'conversations',
          'clean',
          '--yes',
          conversationId,
        ]);
        final cleanupResult = await runner.run(
          executable: cleanupLaunch.executable,
          arguments: cleanupLaunch.arguments,
          summary:
              'Limpiar conversación de heartbeat de ${profile.displayName}',
          profileId: profile.id,
          workingDirectory: temporaryDirectory,
          environment: cleanupLaunch.environment,
          timeout: _agyCleanupTimeout,
          recordActivity: false,
        );
        if (!_cleanupDidNotDelete(cleanupResult)) return;
        lastFailure = _describeCleanupFailure(conversationId, cleanupResult);
      } catch (error) {
        lastFailure =
            'No se pudo limpiar la conversación de heartbeat '
            '$conversationId: ${ProcessRunner.sanitizeOutput(error.toString())}';
      }
    }
    if (lastFailure != null) {
      await _recordAgyCleanupFailure(profile: profile, message: lastFailure);
    }
  }

  Future<void> _recordAgyCleanupFailure({
    required Profile profile,
    required String message,
  }) async {
    try {
      await runner.addInternalLog(
        summary: 'Limpiar conversación de heartbeat de ${profile.displayName}',
        status: 'error',
        output: ProcessRunner.sanitizeOutput(message),
        profileId: profile.id,
        command: 'agy conversations clean --yes',
      );
    } catch (_) {
      // Best-effort diagnostics must never turn a completed heartbeat into a failure.
    }
  }

  static bool _cleanupDidNotDelete(SafeProcessResult result) =>
      !result.succeeded || _cleanupSkippedPattern.hasMatch(result.stdout);

  static String _describeCleanupFailure(
    String conversationId,
    SafeProcessResult result,
  ) {
    if (result.timedOut) {
      return 'La limpieza de la conversación de heartbeat $conversationId excedió el tiempo de espera.';
    }
    final detail = result.combinedOutput;
    if (detail.isNotEmpty) {
      return 'No se pudo limpiar la conversación de heartbeat '
          '$conversationId (código ${result.exitCode}): '
          '${ProcessRunner.sanitizeOutput(detail)}';
    }
    return 'No se pudo limpiar la conversación de heartbeat '
        '$conversationId (código ${result.exitCode}).';
  }

  static ({Map<String, dynamic>? payload, String? conversationId})
  _extractAgyOutput(String output) {
    final direct = _tryDecodeJsonMap(output.trim());
    if (direct != null) {
      return (
        payload: direct,
        conversationId: _validConversationId(direct['conversation_id']),
      );
    }

    Map<String, dynamic>? payload;
    String? conversationId;
    for (final line in output.split(RegExp(r'\r?\n'))) {
      final map = _tryDecodeJsonMap(line.trim());
      if (map == null) continue;
      conversationId ??= _validConversationId(map['conversation_id']);
      if (map.containsKey('status') ||
          map.containsKey('response') ||
          map.containsKey('error')) {
        payload = map;
      } else {
        payload ??= map;
      }
    }
    if (payload != null || conversationId != null) {
      return (payload: payload, conversationId: conversationId);
    }

    final start = output.indexOf('{');
    final end = output.lastIndexOf('}');
    if (start >= 0 && end > start) {
      final sliced = _tryDecodeJsonMap(output.substring(start, end + 1));
      if (sliced != null) {
        return (
          payload: sliced,
          conversationId: _validConversationId(sliced['conversation_id']),
        );
      }
    }
    return (payload: null, conversationId: null);
  }

  static Map<String, dynamic>? _tryDecodeJsonMap(String candidate) {
    if (!candidate.startsWith('{') || !candidate.endsWith('}')) return null;
    try {
      final decoded = jsonDecode(candidate);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  static String? _validConversationId(Object? value) {
    final id = _nonEmptyString(value);
    if (id == null || !_safeConversationIdPattern.hasMatch(id)) return null;
    return id;
  }

  static String? _nonEmptyString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static _HeartbeatProcessLaunch _buildLaunch(
    Profile profile,
    List<String> childArguments,
  ) {
    final profileHome = p.normalize(p.absolute(profile.profileHome));
    if (profile.source == ProfileSource.defaultProfile) {
      return _HeartbeatProcessLaunch(
        executable: 'codex',
        arguments: childArguments,
        environment: {'CODEX_HOME': profileHome, 'NO_COLOR': '1'},
      );
    }

    final provider = profileProvider(profile.toolKey);
    final toolDirectory = p.dirname(profileHome);
    if (p.basename(toolDirectory) != provider.multiCliTool) {
      throw StateError(
        'La ubicación del perfil no coincide con su herramienta.',
      );
    }
    return _HeartbeatProcessLaunch(
      executable: 'nini-agents',
      arguments: [
        'exec',
        provider.profileSpec(profile.profileName),
        '--',
        ...childArguments,
      ],
      environment: {'MULTICLI_HOME': p.dirname(toolDirectory), 'NO_COLOR': '1'},
    );
  }
}

final class _HeartbeatProcessLaunch {
  const _HeartbeatProcessLaunch({
    required this.executable,
    required this.arguments,
    required this.environment,
  });

  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
}
