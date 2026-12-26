import 'package:nini_hub/features/activity/application/activity_history.dart';
import 'package:nini_hub/features/activity/domain/activity_log.dart';

enum ActivityStatusFilter { all, running, error }

enum ActivityOperation { load, clear }

/// One row of the log: a single record or a round of routine reads.
sealed class ActivityEntry {
  const ActivityEntry();
}

final class ActivityLogEntry extends ActivityEntry {
  const ActivityLogEntry(this.log);

  final ActivityLog log;
}

final class ActivityRoutineEntry extends ActivityEntry {
  ActivityRoutineEntry({required this.id, required List<ActivityLog> logs})
    : logs = List.unmodifiable(logs);

  /// Stable while newer reads join the same round.
  final String id;

  /// Newest first, like the rest of the log.
  final List<ActivityLog> logs;

  int get profileCount => {for (final log in logs) log.profileId}.length;
}

/// A quota read that went well: it repeats for every account all day long and
/// hides the records that need attention.
bool isRoutineUsageRead(ActivityLog log) =>
    log.status == ActivityLogStatus.success &&
    log.profileId != null &&
    log.summary.startsWith('Actualizar ') &&
    (log.command == 'codex app-server metadata' ||
        log.command.endsWith('/api/oauth/usage') ||
        log.command.contains(' -p /usage '));

final class ActivityState {
  ActivityState({
    ActivityHistorySnapshot? snapshot,
    this.isInitialized = false,
    this.search = '',
    this.statusFilter = ActivityStatusFilter.all,
    this.profileFilter,
    this.selectedLogId,
    this.operation,
    this.errorMessage,
    this.failure,
  }) : snapshot = snapshot ?? ActivityHistorySnapshot(logs: const []);

  static const _unset = Object();

  /// Length of a round; matches how often accounts are read automatically.
  static const _routineRound = Duration(minutes: 15);

  final ActivityHistorySnapshot snapshot;
  final bool isInitialized;
  final String search;
  final ActivityStatusFilter statusFilter;
  final String? profileFilter;
  final String? selectedLogId;
  final ActivityOperation? operation;
  final String? errorMessage;
  final Object? failure;

  List<ActivityLog> get logs => snapshot.logs;

  bool get isFiltered =>
      search.trim().isNotEmpty ||
      statusFilter != ActivityStatusFilter.all ||
      profileFilter != null;

  /// The visible logs with routine reads folded by round. Any filter shows
  /// every match on its own row.
  List<ActivityEntry> get visibleEntries {
    final visible = visibleLogs;
    if (isFiltered) {
      return [for (final log in visible) ActivityLogEntry(log)];
    }
    final rounds = <int, List<ActivityLog>>{};
    for (final log in visible) {
      if (isRoutineUsageRead(log)) {
        rounds.putIfAbsent(_roundOf(log), () => []).add(log);
      }
    }
    final entries = <ActivityEntry>[];
    for (final log in visible) {
      final round = isRoutineUsageRead(log) ? rounds[_roundOf(log)]! : null;
      if (round == null || round.length == 1) {
        entries.add(ActivityLogEntry(log));
      } else if (identical(round.first, log)) {
        entries.add(
          ActivityRoutineEntry(id: 'round-${_roundOf(log)}', logs: round),
        );
      }
    }
    return entries;
  }

  static int _roundOf(ActivityLog log) =>
      log.startedAt.millisecondsSinceEpoch ~/ _routineRound.inMilliseconds;

  List<ActivityLog> get visibleLogs {
    final normalizedSearch = search.trim().toLowerCase();
    if (!isFiltered) return logs;
    return List.unmodifiable(
      logs.where((log) {
        final statusMatches = switch (statusFilter) {
          ActivityStatusFilter.all => true,
          ActivityStatusFilter.running =>
            log.status == ActivityLogStatus.running,
          // Every status the list paints as a failure belongs to this filter.
          ActivityStatusFilter.error =>
            log.status == ActivityLogStatus.error ||
                log.status == ActivityLogStatus.timeout ||
                log.status == ActivityLogStatus.unknown,
        };
        final textMatches =
            normalizedSearch.isEmpty ||
            log.summary.toLowerCase().contains(normalizedSearch) ||
            log.command.toLowerCase().contains(normalizedSearch) ||
            log.output.toLowerCase().contains(normalizedSearch);
        final profileMatches =
            profileFilter == null || log.profileId == profileFilter;
        return statusMatches && profileMatches && textMatches;
      }),
    );
  }

  ActivityLog? get selectedLog {
    final visible = visibleLogs;
    if (visible.isEmpty) return null;
    final selectedId = selectedLogId;
    if (selectedId != null) {
      for (final log in visible) {
        if (log.id == selectedId) return log;
      }
    }
    return visible.first;
  }

  bool get isBusy => operation != null;

  bool get isLoading => operation == ActivityOperation.load;

  bool get isClearing => operation == ActivityOperation.clear;

  ActivityState copyWith({
    ActivityHistorySnapshot? snapshot,
    bool? isInitialized,
    String? search,
    ActivityStatusFilter? statusFilter,
    Object? profileFilter = _unset,
    Object? selectedLogId = _unset,
    Object? operation = _unset,
    Object? errorMessage = _unset,
    Object? failure = _unset,
  }) => ActivityState(
    snapshot: snapshot ?? this.snapshot,
    isInitialized: isInitialized ?? this.isInitialized,
    search: search ?? this.search,
    statusFilter: statusFilter ?? this.statusFilter,
    profileFilter: identical(profileFilter, _unset)
        ? this.profileFilter
        : profileFilter as String?,
    selectedLogId: identical(selectedLogId, _unset)
        ? this.selectedLogId
        : selectedLogId as String?,
    operation: identical(operation, _unset)
        ? this.operation
        : operation as ActivityOperation?,
    errorMessage: identical(errorMessage, _unset)
        ? this.errorMessage
        : errorMessage as String?,
    failure: identical(failure, _unset) ? this.failure : failure,
  );
}
