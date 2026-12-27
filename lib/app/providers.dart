import 'package:nini_hub/features/accounts/application/create_linked_account.dart';
import 'package:nini_hub/features/profiles/data/nini_agents_profile_draft_store.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'dart:async';

import 'package:nini_hub/features/usage/application/spend_expiring_reset_credits.dart';
import 'package:nini_hub/features/usage/application/usage_auto_refresh.dart';
import 'package:nini_hub/features/usage/data/dart_usage_auto_refresh_scheduler.dart';
import 'package:nini_hub/features/usage/data/serial_usage_operation_gate.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/core/process/nini_agents_read_client.dart';
import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/accounts/application/account_device_auth.dart';
import 'package:nini_hub/features/accounts/application/account_management.dart';
import 'package:nini_hub/features/accounts/data/agy_account_device_auth_gateway.dart';
import 'package:nini_hub/features/accounts/data/claude_account_device_auth_gateway.dart';
import 'package:nini_hub/features/accounts/data/codex_account_device_auth_gateway.dart';
import 'package:nini_hub/features/accounts/data/drift_account_authentication_store.dart';
import 'package:nini_hub/features/accounts/data/drift_account_repository.dart';
import 'package:nini_hub/features/accounts/data/process_account_device_auth_activity_recorder.dart';
import 'package:nini_hub/features/accounts/data/provider_account_device_auth_gateway.dart';
import 'package:nini_hub/features/accounts/domain/account_device_auth.dart';
import 'package:nini_hub/features/accounts/presentation/controllers/accounts_controller.dart';
import 'package:nini_hub/features/accounts/presentation/state/accounts_state.dart';
import 'package:nini_hub/features/activity/application/activity_history.dart';
import 'package:nini_hub/features/activity/data/drift_activity_repository.dart';
import 'package:nini_hub/features/activity/presentation/controllers/activity_controller.dart';
import 'package:nini_hub/features/activity/presentation/state/activity_state.dart';
import 'package:nini_hub/features/heartbeat/application/heartbeat.dart';
import 'package:nini_hub/features/heartbeat/data/codex_heartbeat_quota_probe.dart';
import 'package:nini_hub/features/heartbeat/data/dart_heartbeat_runtime.dart';
import 'package:nini_hub/features/heartbeat/data/dart_heartbeat_scheduler.dart';
import 'package:nini_hub/features/heartbeat/data/drift_heartbeat_repository.dart';
import 'package:nini_hub/features/heartbeat/data/heartbeat_usage_keep_alive_scheduler.dart';
import 'package:nini_hub/features/heartbeat/data/process_heartbeat_activity_recorder.dart';
import 'package:nini_hub/features/heartbeat/data/process_heartbeat_command_gateway.dart';
import 'package:nini_hub/features/heartbeat/domain/heartbeat.dart';
import 'package:nini_hub/features/heartbeat/domain/heartbeat_policy.dart';
import 'package:nini_hub/features/heartbeat/presentation/controllers/heartbeat_controller.dart';
import 'package:nini_hub/features/heartbeat/presentation/state/heartbeat_state.dart';
import 'package:nini_hub/features/profiles/application/profile_management.dart';
import 'package:nini_hub/features/profiles/data/drift_agent_profile_repository.dart';
import 'package:nini_hub/features/profiles/data/drift_profile_repository.dart';
import 'package:nini_hub/features/profiles/data/nini_agents_profile_lifecycle.dart';
import 'package:nini_hub/features/profiles/data/profile_discovery_service.dart';
import 'package:nini_hub/features/profiles/presentation/controllers/profiles_controller.dart';
import 'package:nini_hub/features/profiles/presentation/state/profiles_state.dart';
import 'package:nini_hub/features/settings/application/settings.dart';
import 'package:nini_hub/features/settings/data/desktop_settings_runtime.dart';
import 'package:nini_hub/features/settings/data/drift_settings_repository.dart';
import 'package:nini_hub/features/settings/data/nini_agents_mcp_sync_gateway.dart';
import 'package:nini_hub/features/settings/domain/mcp_sync_gateway.dart';
import 'package:nini_hub/features/settings/presentation/controllers/settings_controller.dart';
import 'package:nini_hub/features/settings/presentation/state/settings_state.dart';
import 'package:nini_hub/features/usage/application/usage_calendar.dart';
import 'package:nini_hub/features/usage/application/usage_refresh.dart';
import 'package:nini_hub/features/usage/application/usage_reset_credit.dart';
import 'package:nini_hub/features/usage/data/agy_usage_provider.dart';
import 'package:nini_hub/features/usage/data/claude_usage_provider.dart';
import 'package:nini_hub/features/usage/data/codex_reset_credit_consumer.dart';
import 'package:nini_hub/features/usage/data/codex_usage_provider.dart';
import 'package:nini_hub/features/usage/data/drift_usage_calendar_repository.dart';
import 'package:nini_hub/features/usage/data/drift_usage_snapshot_repository.dart';
import 'package:nini_hub/features/usage/data/process_usage_activity_recorder.dart';
import 'package:nini_hub/features/usage/data/tool_usage_provider.dart';
import 'package:nini_hub/features/usage/domain/usage_ports.dart';
import 'package:nini_hub/features/usage/presentation/controllers/usage_controller.dart';
import 'package:nini_hub/features/usage/presentation/controllers/usage_refresh_coordinator.dart';
import 'package:nini_hub/features/usage/presentation/state/usage_state.dart';
import 'package:nini_hub/features/workspaces/application/launch_agent.dart';
import 'package:nini_hub/features/workspaces/application/workspace_history.dart';
import 'package:nini_hub/features/workspaces/data/desktop_workspace_runtime.dart';
import 'package:nini_hub/features/workspaces/data/drift_workspace_repository.dart';
import 'package:nini_hub/features/workspaces/data/drift_workspace_selection_store.dart';
import 'package:nini_hub/features/workspaces/data/nini_agents_agent_launcher.dart';
import 'package:nini_hub/features/workspaces/presentation/controllers/workspace_controller.dart';
import 'package:nini_hub/features/workspaces/presentation/state/workspace_state.dart';
import 'package:nini_hub/providers/antigravity/agy_auth_login_client.dart';
import 'package:nini_hub/providers/antigravity/agy_usage_client.dart';
import 'package:nini_hub/providers/claude/claude_auth_login_client.dart';
import 'package:nini_hub/providers/claude/claude_usage_client.dart';
import 'package:nini_hub/providers/codex/codex_client_runtime.dart';
import 'package:uuid/uuid.dart';

typedef WorkspaceDirectoryPicker =
    Future<String?> Function(String? initialDirectory);

final databaseProvider = Provider<AppDatabase>((ref) {
  throw StateError(
    'databaseProvider must receive the database prepared by DatabaseBootstrap.',
  );
});

final processRunnerProvider = Provider<ProcessRunner>(
  (ref) => ProcessRunner(ref.watch(databaseProvider)),
);

final niniAgentsClientProvider = Provider<NiniAgentsReadClient>(
  (ref) => NiniAgentsReadClient(ref.watch(processRunnerProvider)),
);

final codexClientRuntimeProvider = Provider<CodexClientRuntime>(
  (ref) => CodexClientRuntime(),
);

final accountDeviceAuthGatewayProvider = Provider<AccountDeviceAuthGateway>(
  (ref) => ProviderAccountDeviceAuthGateway({
    'codex': CodexAccountDeviceAuthGateway(
      ref.watch(codexClientRuntimeProvider),
    ),
    'claude-cli': ClaudeAccountDeviceAuthGateway(const ClaudeAuthLoginClient()),
    'agy-cli': AgyAccountDeviceAuthGateway(const AgyAuthLoginClient()),
  }),
);

final usageProviderProvider = Provider<UsageProvider>(
  (ref) => ToolUsageProvider({
    'codex': CodexUsageProvider.current(
      () => ref.read(codexClientRuntimeProvider).current,
    ),
    'claude-cli': ClaudeUsageProvider(
      ClaudeUsageClient(
        renewSession: const ClaudeAuthLoginClient().renewSession,
      ),
    ),
    'agy-cli': const AgyUsageProvider(AgyUsageClient()),
  }),
);

/// Reads one account because the user asked for it. Unlike the automatic and
/// batch reads, a Claude one-year token may spend a minimal message here.
final requestedUsageProviderProvider = Provider<UsageProvider>((ref) {
  final shared = ref.watch(usageProviderProvider);
  if (shared is! ToolUsageProvider) return shared;
  return ToolUsageProvider({
    ...shared.providers,
    'claude-cli': ClaudeUsageProvider(
      ClaudeUsageClient(
        renewSession: const ClaudeAuthLoginClient().renewSession,
        requestLimits: ProcessHeartbeatCommandGateway(
          ref.watch(processRunnerProvider),
        ).requestClaudeLimits,
      ),
    ),
  });
});

final usageOperationGateProvider = Provider<UsageOperationGate>(
  (ref) => SerialUsageOperationGate(
    concurrency: () =>
        ref.read(settingsControllerProvider).preferences.concurrency,
  ),
);

final Provider<UsageAutoRefresh>
usageAutoRefreshProvider = Provider<UsageAutoRefresh>((ref) {
  final database = ref.watch(databaseProvider);
  final profiles = DriftProfileRepository(database);
  final runner = ref.watch(processRunnerProvider);
  late final UsageAutoRefresh service;
  final refresh = RefreshProfileUsage(
    provider: ref.watch(usageProviderProvider),
    repository: DriftUsageSnapshotRepository(database),
    activity: ProcessUsageActivityRecorder(runner),
    canPersist: (profile) => service.canPersist(profile),
    keepAlive: ref.watch(heartbeatUsageKeepAliveProvider),
  );
  service = UsageAutoRefresh(
    profiles: profiles,
    gate: ref.watch(usageOperationGateProvider),
    refresh: refresh.call,
    now: () => DateTime.now().toUtc(),
    isBlocked: () {
      final accounts = ref.read(accountsControllerProvider);
      return (accounts.isBusy && !accounts.isLoading) ||
          accounts.authRefreshingProfileIds.isNotEmpty ||
          ref.read(profilesControllerProvider).isBusy;
    },
    concurrency: ref.read(settingsControllerProvider).preferences.concurrency,
    publish: (id, snapshot) => ref
        .read(usageControllerProvider.notifier)
        .projectPersistedSnapshot(id, snapshot),
    synchronize: () =>
        ref.read(usageRefreshCoordinatorProvider).synchronizePersistedUsage(),
    onFailure: (id, error) => runner.addInternalLog(
      summary: 'Actualizar cuotas pendientes',
      status: 'error',
      output: ProcessRunner.sanitizeOutput(error.toString()),
      profileId: id,
      command: 'usage automatic refresh',
    ),
  );
  ref.onDispose(service.dispose);
  ref.listen(accountsControllerProvider, (previous, state) {
    if (state.isBusy &&
        !state.isLoading &&
        previous?.operation != state.operation) {
      service.invalidatePendingReads();
    }
    if (state.isInitialized) service.replaceAccounts(state.accounts);
  }, fireImmediately: true);
  ref.listen(profilesControllerProvider, (previous, state) {
    if (state.isBusy && previous?.operation != state.operation) {
      service.invalidatePendingReads();
    }
  });
  return service;
});

final usageAutoRefreshSchedulerProvider =
    Provider<DartUsageAutoRefreshScheduler>((ref) {
      final service = ref.watch(usageAutoRefreshProvider);
      final scheduler = DartUsageAutoRefreshScheduler(
        check: service.refreshDue,
        nextAt: () => service.nextAt,
      );
      ref.onDispose(scheduler.dispose);
      ref.listen(accountsControllerProvider, (_, _) => scheduler.reschedule());
      ref.listen(
        usageControllerProvider.select(
          (state) => state.latestSnapshotByProfile,
        ),
        (_, _) => scheduler.reschedule(),
      );
      scheduler.start();
      return scheduler;
    });

final Provider<SpendExpiringResetCredits>
spendExpiringResetCreditsProvider = Provider<SpendExpiringResetCredits>((ref) {
  final database = ref.watch(databaseProvider);
  final profiles = DriftProfileRepository(database);
  final runner = ref.watch(processRunnerProvider);
  final activity = ProcessUsageActivityRecorder(runner);
  bool isBlocked() {
    final accounts = ref.read(accountsControllerProvider);
    return (accounts.isBusy && !accounts.isLoading) ||
        accounts.authRefreshingProfileIds.isNotEmpty ||
        ref.read(profilesControllerProvider).isBusy;
  }

  // The service holds the operation gate; neither step may take it again.
  final read = RefreshProfileUsage(
    provider: ref.watch(usageProviderProvider),
    repository: DriftUsageSnapshotRepository(database),
    activity: activity,
    onPersisted: (id, snapshot) =>
        ref.read(usageAutoRefreshProvider).observe(id, snapshot),
    canPersist: (profile) async {
      final current = await profiles.findById(profile.id);
      return current != null &&
          UsageAutoRefresh.eligible(current) &&
          UsageAutoRefresh.sameIdentity(current, profile);
    },
  );
  final consume = ConsumeResetCredit(
    discovery: ref.watch(profileDiscoveryProvider),
    consumer: CodexResetCreditConsumer.current(
      () => ref.read(codexClientRuntimeProvider).current,
    ),
    activity: activity,
    newAttemptId: const Uuid().v4,
  );
  final service = SpendExpiringResetCredits(
    profiles: profiles,
    gate: ref.watch(usageOperationGateProvider),
    read: read.call,
    spend: (id, {required attemptId, required creditId}) =>
        consume(id, attemptId: attemptId, creditId: creditId, automatic: true),
    newAttemptId: const Uuid().v4,
    now: () => DateTime.now().toUtc(),
    isEnabled: () =>
        ref.read(settingsControllerProvider).preferences.spendExpiringResets,
    isBlocked: isBlocked,
    publish: (id, snapshot) => ref
        .read(usageControllerProvider.notifier)
        .projectPersistedSnapshot(id, snapshot),
    synchronize: () =>
        ref.read(usageRefreshCoordinatorProvider).synchronizePersistedUsage(),
    onFailure: (id, error) => runner.addInternalLog(
      summary: 'Usar resets por vencer',
      status: 'error',
      output: ProcessRunner.sanitizeOutput(error.toString()),
      profileId: id,
      command: 'usage expiring resets',
    ),
  );
  ref.onDispose(service.dispose);
  ref.listen(accountsControllerProvider, (_, state) {
    if (state.isInitialized) service.replaceAccounts(state.accounts);
  }, fireImmediately: true);
  return service;
});

final expiringResetCreditSchedulerProvider =
    Provider<DartUsageAutoRefreshScheduler>((ref) {
      final service = ref.watch(spendExpiringResetCreditsProvider);
      final scheduler = DartUsageAutoRefreshScheduler(
        check: service.spendDue,
        nextAt: () => service.nextAt,
      );
      ref.onDispose(scheduler.dispose);
      ref.listen(accountsControllerProvider, (_, _) => scheduler.reschedule());
      scheduler.start();
      return scheduler;
    });

final heartbeatRepositoryProvider = Provider<DriftHeartbeatRepository>(
  (ref) => DriftHeartbeatRepository(ref.watch(databaseProvider)),
);

final Provider<DartHeartbeatScheduler> heartbeatSchedulerProvider =
    Provider<DartHeartbeatScheduler>((ref) {
      final scheduler = DartHeartbeatScheduler(
        onScheduledProbe: (profileId) =>
            ref.read(heartbeatScheduledProbeProvider)(profileId),
      );
      ref.onDispose(scheduler.dispose);
      return scheduler;
    });

final heartbeatExecuteProvider = Provider<ExecuteHeartbeat>((ref) {
  final runner = ref.watch(processRunnerProvider);
  return ExecuteHeartbeat(
    policy: const HeartbeatPolicy(),
    repository: ref.watch(heartbeatRepositoryProvider),
    command: ProcessHeartbeatCommandGateway(runner),
    probe: ref.watch(heartbeatQuotaProbeProvider),
    scheduler: ref.watch(heartbeatSchedulerProvider),
    clock: const SystemHeartbeatClock(),
    delay: const DartHeartbeatDelay(),
    activity: ProcessHeartbeatActivityRecorder(runner),
  );
});

final heartbeatQuotaProbeProvider = Provider<ProviderHeartbeatQuotaProbe>(
  (ref) => ProviderHeartbeatQuotaProbe(ref.watch(usageProviderProvider)),
);

final heartbeatObserveUsageProvider = Provider<ObserveHeartbeatUsage>((ref) {
  final repository = ref.watch(heartbeatRepositoryProvider);
  return ObserveHeartbeatUsage(
    policy: const HeartbeatPolicy(),
    repository: repository,
    history: repository,
    scheduler: ref.watch(heartbeatSchedulerProvider),
    clock: const SystemHeartbeatClock(),
    activity: ProcessHeartbeatActivityRecorder(
      ref.watch(processRunnerProvider),
    ),
    execute: ref.watch(heartbeatExecuteProvider),
  );
});

final heartbeatProbeProvider = Provider<ProbeHeartbeat>(
  (ref) => ProbeHeartbeat(
    profiles: DriftProfileRepository(ref.watch(databaseProvider)),
    probe: ref.watch(heartbeatQuotaProbeProvider),
    scheduler: ref.watch(heartbeatSchedulerProvider),
    observe: ref.watch(heartbeatObserveUsageProvider),
    recentSnapshot: (id) =>
        ref.read(usageAutoRefreshProvider).recentSnapshot(id),
  ),
);

final heartbeatUsageSnapshotPublisherProvider =
    Provider<HeartbeatUsageSnapshotPublisher>((ref) {
      final repository = DriftUsageSnapshotRepository(
        ref.watch(databaseProvider),
      );
      return ({required profileId, required snapshot, previousSnapshot}) async {
        final automatic = ref.read(usageAutoRefreshProvider);
        if (!automatic.hasObservedSnapshot(profileId, snapshot)) {
          await repository.saveSnapshots(
            profileId: profileId,
            snapshots: [?previousSnapshot, snapshot],
          );
          automatic.observe(profileId, snapshot);
        }
        ref
            .read(usageControllerProvider.notifier)
            .projectPersistedSnapshot(profileId, snapshot);
        await ref
            .read(usageRefreshCoordinatorProvider)
            .synchronizePersistedUsage();
      };
    });

final heartbeatCompleteOperationProvider = Provider<CompleteHeartbeatOperation>(
  (ref) => CompleteHeartbeatOperation(
    operationGate: ref.watch(usageOperationGateProvider),
    scheduler: ref.watch(heartbeatSchedulerProvider),
    publish: ref.watch(heartbeatUsageSnapshotPublisherProvider),
  ),
);

final Provider<HeartbeatScheduledProbe> heartbeatScheduledProbeProvider =
    Provider<HeartbeatScheduledProbe>(
      (ref) => (profileId) async {
        try {
          await ref
              .read(heartbeatSchedulerProvider)
              .enqueueOperation<HeartbeatRunResult>(
                profileId: profileId,
                operation: () => ref.read(heartbeatCompleteOperationProvider)(
                  profileId: profileId,
                  requireRetained: true,
                  operation: () => ref.read(heartbeatProbeProvider)(profileId),
                ),
              );
        } catch (error) {
          await ref
              .read(processRunnerProvider)
              .addInternalLog(
                summary: 'Actualizar datos después del heartbeat',
                status: 'error',
                output: ProcessRunner.sanitizeOutput(error.toString()),
                profileId: profileId,
                command: 'heartbeat scheduled update',
              );
        }
      },
    );

final runHeartbeatUseCaseProvider = Provider<RunHeartbeat>(
  (ref) => RunHeartbeat(
    observe: ref.watch(heartbeatObserveUsageProvider),
    discovery: ref.watch(profileDiscoveryProvider),
    repository: ref.watch(heartbeatRepositoryProvider),
    scheduler: ref.watch(heartbeatSchedulerProvider),
    execute: ref.watch(heartbeatExecuteProvider),
  ),
);

final heartbeatRunnerProvider = Provider<HeartbeatRunner>((ref) {
  return ({required profileId, expectedWindowMinutes}) async {
    final scheduler = ref.read(heartbeatSchedulerProvider);
    if (!scheduler.enabled) {
      return const HeartbeatRunResult(
        outcome: HeartbeatOutcome.skipped,
        message: 'El inicio de ventanas está desactivado.',
      );
    }
    return await scheduler.enqueueOperation<HeartbeatRunResult>(
          profileId: profileId,
          operation: () => ref.read(heartbeatCompleteOperationProvider)(
            profileId: profileId,
            operation: () => ref.read(runHeartbeatUseCaseProvider)(
              profileId: profileId,
              expectedWindowMinutes: expectedWindowMinutes,
            ),
          ),
        ) ??
        const HeartbeatRunResult(
          outcome: HeartbeatOutcome.skipped,
          message: 'Ya hay un heartbeat en curso para esta cuenta.',
        );
  };
});

final heartbeatUsageKeepAliveProvider = Provider<UsageKeepAliveScheduler>(
  (ref) => HeartbeatUsageKeepAliveScheduler(
    operationGate: ref.watch(usageOperationGateProvider),
    scheduler: ref.watch(heartbeatSchedulerProvider),
    runner: ref.watch(processRunnerProvider),
    observe: ({required profile, required snapshot}) => ref.read(
      heartbeatObserveUsageProvider,
    )(profile: profile, snapshot: snapshot, fromUsageRefresh: true),
    publish: ({required profileId, required snapshot, previousSnapshot}) =>
        ref.read(heartbeatUsageSnapshotPublisherProvider)(
          profileId: profileId,
          snapshot: snapshot,
          previousSnapshot: previousSnapshot,
        ),
  ),
);

final NotifierProvider<HeartbeatController, HeartbeatPresentationState>
heartbeatControllerProvider =
    NotifierProvider<HeartbeatController, HeartbeatPresentationState>(
      () => HeartbeatController.composed(
        (ref) => HeartbeatControllerDependencies(
          runHeartbeat: ref.watch(heartbeatRunnerProvider),
        ),
      ),
    );

final profileDiscoveryProvider = Provider<ProfileDiscoveryService>(
  (ref) => ProfileDiscoveryService(
    ref.watch(databaseProvider),
    ref.watch(niniAgentsClientProvider),
  ),
);

final NotifierProvider<ProfilesController, ProfilesState>
profilesControllerProvider =
    NotifierProvider<ProfilesController, ProfilesState>(
      () => ProfilesController.composed((ref) {
        final database = ref.watch(databaseProvider);
        final repository = DriftProfileRepository(database);
        final discovery = ref.watch(profileDiscoveryProvider);
        final lifecycle = NiniAgentsProfileLifecycle(
          database,
          ref.watch(niniAgentsClientProvider),
          discovery,
        );
        return ProfilesControllerDependencies(
          discoverProfiles: DiscoverProfiles(discovery: discovery),
          createProfile: CreateProfile(
            repository: repository,
            discovery: discovery,
            lifecycle: lifecycle,
          ),
          renameProfile: RenameProfile(
            repository: repository,
            discovery: discovery,
            lifecycle: lifecycle,
          ),
          deleteProfile: DeleteProfile(
            repository: repository,
            discovery: discovery,
            lifecycle: lifecycle,
          ),
          updateProfileDisplay: UpdateProfileDisplay(repository: repository),
        );
      }),
    );

final NotifierProvider<AccountsController, AccountsState>
accountsControllerProvider =
    NotifierProvider<AccountsController, AccountsState>(
      () => AccountsController.composed((ref) {
        final database = ref.watch(databaseProvider);
        final accountRepository = DriftAccountRepository(database);
        final activity = ProcessAccountDeviceAuthActivityRecorder(
          ref.watch(processRunnerProvider),
        );
        final refreshAfterAuth = RefreshProfileUsage(
          operationGate: ref.watch(usageOperationGateProvider),
          onPersisted: (id, snapshot) =>
              ref.read(usageAutoRefreshProvider).observe(id, snapshot),
          provider: ref.watch(usageProviderProvider),
          repository: DriftUsageSnapshotRepository(database),
          activity: ProcessUsageActivityRecorder(
            ref.watch(processRunnerProvider),
          ),
        );
        return AccountsControllerDependencies(
          createLinkedAccount: CreateLinkedAccount(
            drafts: NiniAgentsProfileDraftStore(
              ref.watch(niniAgentsClientProvider),
              ref.watch(profileDiscoveryProvider),
            ),
            gateway: ref.watch(accountDeviceAuthGatewayProvider),
          ),
          loadAccounts: LoadAccounts(repository: accountRepository),
          updateAccount: UpdateAccount(
            accountRepository: accountRepository,
            profileRepository: DriftProfileRepository(database),
          ),
          startDeviceAuth: StartAccountDeviceAuth(
            gateway: ref.watch(accountDeviceAuthGatewayProvider),
            activity: activity,
          ),
          completeDeviceAuth: CompleteAccountDeviceAuth(
            activity: activity,
            authenticationStore: DriftAccountAuthenticationStore(database),
            discovery: ref.watch(profileDiscoveryProvider),
            accountRepository: accountRepository,
            monitorHeartbeatProfiles: (profiles) {
              ref.read(heartbeatSchedulerProvider).monitorProfiles(profiles);
            },
            refreshUsage: refreshAfterAuth.call,
            synchronizeUsageProjections: () =>
                ref.read(usageRefreshCoordinatorProvider).synchronizeCore(),
          ),
        );
      }),
    );

final NotifierProvider<ActivityController, ActivityState>
activityControllerProvider =
    NotifierProvider<ActivityController, ActivityState>(
      () => ActivityController.composed((ref) {
        final repository = DriftActivityRepository(ref.watch(databaseProvider));
        return ActivityControllerDependencies(
          observeActivityHistory: ObserveActivityHistory(
            repository: repository,
          ),
          clearActivityHistory: ClearActivityHistory(repository: repository),
        );
      }),
    );

final NotifierProvider<UsageController, UsageState> usageControllerProvider =
    NotifierProvider<UsageController, UsageState>(
      () => UsageController.composed((ref) {
        final database = ref.watch(databaseProvider);
        RefreshProfileUsage refreshWith(UsageProvider provider) =>
            RefreshProfileUsage(
              completedWhileWaiting: (id) =>
                  ref.read(usageAutoRefreshProvider).recentSnapshot(id),
              operationGate: ref.watch(usageOperationGateProvider),
              onPersisted: (id, snapshot) =>
                  ref.read(usageAutoRefreshProvider).observe(id, snapshot),
              provider: provider,
              repository: DriftUsageSnapshotRepository(database),
              activity: ProcessUsageActivityRecorder(
                ref.watch(processRunnerProvider),
              ),
              keepAlive: ref.watch(heartbeatUsageKeepAliveProvider),
            );
        final discovery = ref.watch(profileDiscoveryProvider);
        return UsageControllerDependencies(
          refreshUsage: RefreshUsage(
            discovery: discovery,
            refreshProfile: refreshWith(
              ref.watch(requestedUsageProviderProvider),
            ),
          ),
          refreshAllUsage: RefreshAllUsage(
            discovery: discovery,
            refreshProfile: refreshWith(ref.watch(usageProviderProvider)),
          ),
          loadUsageCalendar: LoadUsageCalendar(
            repository: DriftUsageCalendarRepository(database),
          ),
          consumeResetCredit: ConsumeResetCredit(
            discovery: discovery,
            consumer: CodexResetCreditConsumer.current(
              () => ref.read(codexClientRuntimeProvider).current,
            ),
            activity: ProcessUsageActivityRecorder(
              ref.watch(processRunnerProvider),
            ),
            operationGate: ref.watch(usageOperationGateProvider),
            newAttemptId: const Uuid().v4,
          ),
          refreshConcurrency: () =>
              ref.read(settingsControllerProvider).preferences.concurrency,
        );
      }),
    );

final usageRefreshCoordinatorProvider = Provider<UsageRefreshCoordinator>(
  (ref) => UsageRefreshCoordinator(
    controller: ref.watch(usageControllerProvider.notifier),
    readState: () => ref.read(usageControllerProvider),
    reloadActivity: () async {
      final loaded = await ref.read(activityControllerProvider.notifier).load();
      if (loaded) return;
      final activity = ref.read(activityControllerProvider);
      if (activity.isBusy) return;
      throw activity.failure ?? StateError('No se pudo cargar el historial.');
    },
    reloadAccounts: () async {
      final loaded = await ref.read(accountsControllerProvider.notifier).load();
      if (loaded) return;
      throw ref.read(accountsControllerProvider).failure ??
          StateError('No se pudieron cargar las cuentas.');
    },
  ),
);

final mcpSyncGatewayProvider = Provider<McpSyncGateway>(
  (ref) => NiniAgentsMcpSyncGateway(
    runner: ref.watch(processRunnerProvider),
    resolveProfilesRoot: ref.watch(profileDiscoveryProvider).profilesRoot,
  ),
);

final NotifierProvider<SettingsController, SettingsState>
settingsControllerProvider =
    NotifierProvider<SettingsController, SettingsState>(
      () => SettingsController.composed((ref) {
        final repository = DriftSettingsRepository(ref.watch(databaseProvider));
        final mcpSync = ref.watch(mcpSyncGatewayProvider);
        final runtime = DesktopSettingsRuntime(
          discovery: ref.watch(profileDiscoveryProvider),
          heartbeatScheduleSetter: ref
              .read(heartbeatSchedulerProvider)
              .configureSchedule,
          requestTimeoutSetter: ref
              .read(codexClientRuntimeProvider)
              .setRequestTimeoutSeconds,
          weeklyKeepAliveEnabledSetter: (enabled) {
            ref.read(heartbeatSchedulerProvider).enabled = enabled;
          },
          monitorWeeklyProfiles: (profiles) {
            ref
                .read(heartbeatSchedulerProvider)
                .monitorProfileIds(profiles.map((profile) => profile.id));
          },
          onProfilesRefreshed: () async {
            final loaded = await ref
                .read(accountsControllerProvider.notifier)
                .load();
            if (loaded) return;
            throw ref.read(accountsControllerProvider).failure ??
                StateError('No se pudieron cargar las cuentas.');
          },
        );
        return SettingsControllerDependencies(
          loadSettings: LoadSettings(repository: repository, runtime: runtime),
          saveSettings: SaveSettings(
            repository: repository,
            runtime: runtime,
            mcpSync: mcpSync,
          ),
          syncMcpServers: SyncMcpServers(gateway: mcpSync),
        );
      }),
    );

final settingsBootstrapProvider = FutureProvider<bool>((ref) async {
  final controller = ref.read(settingsControllerProvider.notifier);
  await Future<void>.delayed(Duration.zero);
  return controller.load();
});

final settingsCardLayoutProvider =
    Provider<({double fontScale, bool compactCards})>((ref) {
      return ref.watch(
        settingsControllerProvider.select(
          (state) => (
            fontScale: state.preferences.fontScale,
            compactCards: state.preferences.compactCards,
          ),
        ),
      );
    });

final workspaceDirectoryPickerProvider = Provider<WorkspaceDirectoryPicker>(
  (ref) =>
      (initialDirectory) => getDirectoryPath(
        initialDirectory: initialDirectory,
        confirmButtonText: 'Usar workspace',
        canCreateDirectories: true,
      ),
);

final workspaceFallbackDirectoryProvider = Provider<String>(
  (ref) => DesktopWorkspaceRuntime.userHomeDirectory(),
);

final workspaceControllerProvider =
    NotifierProvider<WorkspaceController, WorkspaceState>(
      () => WorkspaceController.composed((ref) {
        final database = ref.watch(databaseProvider);
        final repository = DriftWorkspaceRepository(database);
        final selectionStore = DriftWorkspaceSelectionStore(database);
        final runner = ref.watch(processRunnerProvider);
        return WorkspaceControllerDependencies(
          loadWorkspaceHistory: LoadWorkspaceHistory(
            repository: repository,
            selectionStore: selectionStore,
          ),
          addWorkspace: AddWorkspace(
            repository: repository,
            selectionStore: selectionStore,
          ),
          selectWorkspace: SelectWorkspace(
            repository: repository,
            selectionStore: selectionStore,
          ),
          renameWorkspace: RenameWorkspace(repository: repository),
          forgetWorkspace: ForgetWorkspace(
            repository: repository,
            selectionStore: selectionStore,
          ),
          launchAgent: LaunchAgent(
            profileRepository: DriftAgentProfileRepository(database),
            workspaceRepository: repository,
            selectionStore: selectionStore,
            launcher: NiniAgentsAgentLauncher(
              database,
              runner,
              keepTerminalOpenAfterExit: () => ref
                  .read(settingsControllerProvider)
                  .preferences
                  .keepTerminalOpenAfterExit,
              syncMcpBeforeDefaultLaunch: () =>
                  ref.read(mcpSyncGatewayProvider).sync(globalOnly: true),
            ),
          ),
        );
      }),
    );

final appStartupProvider = FutureProvider<void>((ref) async {
  await Future<void>.delayed(Duration.zero);
  final profiles = await ref.watch(profileDiscoveryProvider).discoverProfiles();
  await ref.watch(usageRefreshCoordinatorProvider).synchronizeCore();
  ref
      .read(heartbeatSchedulerProvider)
      .monitorProfileIds(
        profiles
            .where(
              (profile) =>
                  profileProviderOrNull(profile.toolKey)?.heartbeatModel !=
                      null &&
                  profile.isAvailable &&
                  profile.hasAuthFile,
            )
            .map((profile) => profile.id),
      );
  ref.read(usageAutoRefreshSchedulerProvider);
  ref.read(expiringResetCreditSchedulerProvider);
  final accountsState = ref.read(accountsControllerProvider);
  if (accountsState.isInitialized || accountsState.isBusy) return;
  unawaited(ref.read(accountsControllerProvider.notifier).load());
});
