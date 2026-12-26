import 'dart:io';

import 'package:drift/drift.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/profiles/domain/agent_profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/workspaces/data/desktop_workspace_runtime.dart';
import 'package:nini_hub/features/workspaces/domain/agent_launcher.dart';
import 'package:path/path.dart' as p;

final class NiniAgentsAgentLauncher implements AgentLauncher {
  const NiniAgentsAgentLauncher(
    this._database,
    this._runner, {
    required this.keepTerminalOpenAfterExit,
    this.syncMcpBeforeDefaultLaunch,
  });

  final AppDatabase _database;
  final ProcessRunner _runner;
  final bool Function() keepTerminalOpenAfterExit;
  final Future<void> Function()? syncMcpBeforeDefaultLaunch;

  @override
  Future<void> launch(
    AgentProfile profile, {
    required String workingDirectory,
  }) async {
    try {
      final String launchDirectory;
      try {
        launchDirectory = DesktopWorkspaceRuntime.validateWorkingDirectory(
          workingDirectory,
        );
      } on StateError catch (_, stackTrace) {
        Error.throwWithStackTrace(
          const AgentLauncherFailure(
            reason: AgentLauncherFailureReason.workingDirectoryMissing,
          ),
          stackTrace,
        );
      }
      final title = DesktopWorkspaceRuntime.buildTerminalTitle(
        profileName: profile.profileName,
        workingDirectory: launchDirectory,
      );
      final provider = profileProvider(profile.toolKey);
      final keepOpenAfterExit = keepTerminalOpenAfterExit();
      if (profile.profileSource == 'multicli') {
        final profilesRoot = p.dirname(
          p.dirname(p.normalize(p.absolute(profile.profileHome))),
        );
        await _runner.startInTerminal(
          executable: 'nini-agents',
          arguments: [
            'launch',
            provider.profileSpec(profile.profileName),
            if (provider.launchArguments.isNotEmpty) ...[
              '--',
              ...provider.launchArguments,
            ],
          ],
          summary: 'Abrir ${profile.displayName}',
          profileId: profile.id,
          workingDirectory: launchDirectory,
          title: title,
          environment: {
            'MULTICLI_HOME': profilesRoot,
            'NINI_AGENTS_HYPER_TITLE_LOCK': '1',
          },
          keepOpenAfterExit: keepOpenAfterExit,
        );
      } else {
        if (syncMcpBeforeDefaultLaunch != null) {
          try {
            await syncMcpBeforeDefaultLaunch!();
          } catch (_) {
            // Keep principal CLI launch resilient if MCP sync is unavailable.
          }
        }
        await _runner.startInTerminal(
          executable: provider.executable,
          arguments: provider.launchArguments,
          summary: 'Abrir ${provider.productName} principal',
          profileId: profile.id,
          workingDirectory: launchDirectory,
          title: title,
          keepOpenAfterExit: keepOpenAfterExit,
        );
      }
      await (_database.update(
        _database.cliProfiles,
      )..where((row) => row.id.equals(profile.id))).write(
        CliProfilesCompanion(lastLaunchedAt: Value(DateTime.now().toUtc())),
      );
    } on AgentLauncherFailure {
      rethrow;
    } on StateError catch (_, stackTrace) {
      // After the directory check, the runner raises StateError only when no
      // supported terminal (or its helper shell) exists on this machine.
      Error.throwWithStackTrace(
        const AgentLauncherFailure(
          reason: AgentLauncherFailureReason.terminalUnavailable,
        ),
        stackTrace,
      );
    } on ProcessException catch (_, stackTrace) {
      Error.throwWithStackTrace(
        const AgentLauncherFailure(
          reason: AgentLauncherFailureReason.terminalUnavailable,
        ),
        stackTrace,
      );
    } catch (_, stackTrace) {
      Error.throwWithStackTrace(const AgentLauncherFailure(), stackTrace);
    }
  }
}
