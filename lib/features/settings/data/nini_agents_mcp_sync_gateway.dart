import 'dart:io';

import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/settings/domain/mcp_sync_gateway.dart';
import 'package:path/path.dart' as p;

final class NiniAgentsMcpSyncGateway implements McpSyncGateway {
  const NiniAgentsMcpSyncGateway({
    required this.runner,
    required this.resolveProfilesRoot,
    this.executable = 'nini-agents',
    this.timeout = const Duration(seconds: 20),
    this.userHome,
  });

  final ProcessRunner runner;
  final Future<String> Function() resolveProfilesRoot;
  final String executable;
  final Duration timeout;
  final String? userHome;

  @override
  Future<void> sync({
    String? profilesRoot,
    bool globalOnly = false,
    bool recordActivity = false,
  }) async {
    final resolvedRoot = await _resolveEffectiveRoot(profilesRoot);
    final result = await runner.run(
      executable: executable,
      arguments: ['mcp', 'sync', if (globalOnly) '--global-only'],
      summary: 'Sincronizar servidores MCP',
      environment: {'MULTICLI_HOME': resolvedRoot},
      timeout: timeout,
      recordActivity: recordActivity,
    );
    if (!result.succeeded) {
      throw const McpSyncFailure();
    }
  }

  Future<String> _resolveEffectiveRoot(String? rawOverride) async {
    final trimmed = rawOverride?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return resolveProfilesRoot();
    }
    final home =
        userHome ??
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    final expanded = trimmed == '~'
        ? home
        : trimmed.startsWith('~/') || trimmed.startsWith(r'~\')
        ? p.join(home, trimmed.substring(2))
        : trimmed;
    return p.normalize(
      p.isAbsolute(expanded) ? expanded : p.absolute(expanded),
    );
  }
}
