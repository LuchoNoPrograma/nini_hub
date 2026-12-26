import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nini_hub/app/providers.dart';
import 'package:nini_hub/core/formatters.dart';
import 'package:nini_hub/core/widgets/app_primitives.dart';
import 'package:nini_hub/features/activity/domain/activity_log.dart';
import 'package:nini_hub/features/activity/presentation/controllers/activity_controller.dart';
import 'package:nini_hub/features/activity/presentation/state/activity_state.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/profiles/presentation/profile_provider_icon.dart';

class ActivityView extends ConsumerStatefulWidget {
  const ActivityView({super.key});

  @override
  ConsumerState<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends ConsumerState<ActivityView> {
  // The view is rebuilt on every tab switch while the filter lives in the
  // controller, so the field starts from the filter that is still applied.
  late final searchController = TextEditingController(
    text: ref.read(activityControllerProvider).search,
  );

  // Log shown in the inspector during this visit when the user has not picked
  // one. Without it the detail jumped to every newer log while being read.
  String? _shownLogId;

  final Set<String> _expandedRounds = {};

  ActivityLog? _stickySelection(ActivityState state, List<ActivityLog> logs) {
    if (logs.isEmpty) {
      _shownLogId = null;
      return null;
    }
    final wanted = state.selectedLogId ?? _shownLogId;
    var shown = logs.first;
    if (wanted != null) {
      for (final log in logs) {
        if (log.id == wanted) {
          shown = log;
          break;
        }
      }
    }
    _shownLogId = shown.id;
    return shown;
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(activityControllerProvider);
    final controller = ref.read(activityControllerProvider.notifier);
    final logs = state.visibleLogs;
    final selected = _stickySelection(state, logs);
    final profiles = <String, Profile>{
      for (final profile in ref.watch(
        profilesControllerProvider.select((state) => state.profiles),
      ))
        profile.id: profile,
    };

    return Column(
      children: [
        _ActivityToolbar(
          searchController: searchController,
          state: state,
          profiles: profiles,
          visibleCount: logs.length,
          onSearchChanged: controller.setSearch,
          onClearSearch: () {
            searchController.clear();
            controller.setSearch('');
          },
          onStatusChanged: controller.setStatusFilter,
          onProfileChanged: controller.setProfileFilter,
          onClear: state.logs.isEmpty || state.isBusy
              ? null
              : () => _clear(controller),
        ),
        // Fixed height: the list below must not shift when work starts or ends.
        SizedBox(
          height: 2,
          child: state.isBusy
              ? const RepaintBoundary(
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                  ),
                )
              : null,
        ),
        if (state.isInitialized && state.errorMessage != null)
          _ActivityFailureBanner(
            message: state.errorMessage!,
            busy: state.isBusy,
            onRetry: controller.load,
            onDismiss: controller.clearFailure,
          ),
        Expanded(
          child: !state.isInitialized
              ? state.errorMessage != null
                    ? EmptyState(
                        icon: Icons.error_outline,
                        title: 'No se pudo cargar el historial',
                        message: state.errorMessage!,
                        action: FilledButton.icon(
                          onPressed: state.isBusy ? null : controller.load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Reintentar'),
                        ),
                      )
                    : const Center(child: CircularProgressIndicator())
              : logs.isEmpty
              ? EmptyState(
                  icon: Icons.history_outlined,
                  title: state.logs.isEmpty
                      ? 'Aún no hay registros'
                      : 'No hay coincidencias',
                  message: state.logs.isEmpty
                      ? 'Los comandos y sus resultados aparecerán aquí.'
                      : 'Ajusta la búsqueda o quita los filtros.',
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final splitView = constraints.maxWidth >= 780;
                    final timeline = _ActivityTimeline(
                      entries: state.visibleEntries,
                      profiles: profiles,
                      expandedRounds: _expandedRounds,
                      onRoundToggled: (id) => setState(() {
                        if (!_expandedRounds.remove(id)) {
                          _expandedRounds.add(id);
                        }
                      }),
                      selectedId: splitView ? selected?.id : null,
                      onSelected: (log) {
                        controller.selectLog(log.id);
                        if (!splitView) {
                          _showLogDetails(log, profiles[log.profileId]);
                        }
                      },
                    );
                    if (!splitView) return timeline;
                    return Row(
                      children: [
                        Expanded(child: timeline),
                        SizedBox(
                          width: (constraints.maxWidth * .4).clamp(
                            340.0,
                            430.0,
                          ),
                          child: _LogInspector(
                            log: selected,
                            profile: profiles[selected?.profileId],
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showLogDetails(ActivityLog log, Profile? profile) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      constraints: BoxConstraints(
        maxWidth: 720,
        maxHeight: MediaQuery.sizeOf(context).height * .76,
      ),
      // Watches the log by id so a command that was still running shows its
      // result when it finishes.
      builder: (_) => Consumer(
        builder: (context, sheetRef, _) {
          final current = sheetRef.watch(
            activityControllerProvider.select((state) {
              for (final item in state.logs) {
                if (item.id == log.id) return item;
              }
              return null;
            }),
          );
          return _LogInspector(
            log: current ?? log,
            profile: profile,
            sheet: true,
          );
        },
      ),
    );
  }

  Future<void> _clear(ActivityController controller) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Limpiar historial'),
        content: const Text(
          'Se eliminarán los registros locales de operaciones. Los perfiles, '
          'credenciales y capturas de uso no cambian.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Limpiar'),
          ),
        ],
      ),
    );
    if (accepted == true) await controller.clear();
  }
}

class _ActivityFailureBanner extends StatelessWidget {
  const _ActivityFailureBanner({
    required this.message,
    required this.busy,
    required this.onRetry,
    required this.onDismiss,
  });

  final String message;
  final bool busy;
  final Future<bool> Function() onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 8, 10, 8),
      color: theme.colorScheme.errorContainer,
      child: Row(
        children: [
          Icon(Icons.error_outline, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
          TextButton(
            onPressed: busy ? null : onRetry,
            child: const Text('Reintentar'),
          ),
          IconButton(
            tooltip: 'Cerrar mensaje',
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 17),
          ),
        ],
      ),
    );
  }
}

class _ActivityToolbar extends StatelessWidget {
  const _ActivityToolbar({
    required this.searchController,
    required this.state,
    required this.profiles,
    required this.visibleCount,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onStatusChanged,
    required this.onProfileChanged,
    required this.onClear,
  });

  final TextEditingController searchController;
  final ActivityState state;
  final Map<String, Profile> profiles;
  final int visibleCount;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final ValueChanged<ActivityStatusFilter> onStatusChanged;
  final ValueChanged<String?> onProfileChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalCount = state.logs.length;
    final title = Text('Log', style: theme.textTheme.headlineMedium);
    final search = TextField(
      key: const ValueKey('activity-search'),
      controller: searchController,
      onChanged: onSearchChanged,
      decoration: InputDecoration(
        hintText: 'Buscar en el log',
        prefixIcon: const Icon(Icons.search, size: 16),
        suffixIcon: searchController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Borrar búsqueda',
                onPressed: onClearSearch,
                icon: const Icon(Icons.close, size: 15),
              ),
      ),
    );
    final count = Text(
      visibleCount == totalCount
          ? '$totalCount eventos'
          : '$visibleCount de $totalCount',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final filters = [
      _ProfileMenu(
        value: state.profileFilter,
        logs: state.logs,
        profiles: profiles,
        onChanged: onProfileChanged,
      ),
      _StatusMenu(value: state.statusFilter, onChanged: onStatusChanged),
    ];
    final clear = AppIconButton(
      tooltip: 'Limpiar historial',
      onPressed: onClear,
      icon: Icons.delete_sweep_outlined,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 11, 12, 11),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 780) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    title,
                    const SizedBox(width: 12),
                    Expanded(child: count),
                    clear,
                  ],
                ),
                const SizedBox(height: 8),
                search,
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: filters),
              ],
            );
          }
          return Row(
            children: [
              title,
              const SizedBox(width: 20),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: search,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              count,
              const SizedBox(width: 14),
              filters.first,
              const SizedBox(width: 8),
              filters.last,
              const SizedBox(width: 4),
              clear,
            ],
          );
        },
      ),
    );
  }
}

class _FilterField extends StatelessWidget {
  const _FilterField({
    required this.icon,
    required this.label,
    required this.active,
  });

  final Widget icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: active
            ? theme.colorScheme.primary.withValues(alpha: .1)
            : theme.colorScheme.surfaceContainer,
        border: Border.all(
          color: active ? theme.colorScheme.primary : theme.colorScheme.outline,
        ),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 7),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.expand_more,
            size: 15,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _ProfileMenu extends StatelessWidget {
  const _ProfileMenu({
    required this.value,
    required this.logs,
    required this.profiles,
    required this.onChanged,
  });

  // A popup menu reports a null value as a dismissal.
  static const _all = '';

  final String? value;
  final List<ActivityLog> logs;
  final Map<String, Profile> profiles;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = profiles[value];
    return PopupMenuButton<String>(
      tooltip: 'Filtrar por cuenta',
      popUpAnimationStyle: appMenuAnimationStyle,
      constraints: const BoxConstraints(
        minWidth: 220,
        maxWidth: 320,
        maxHeight: 420,
      ),
      initialValue: value ?? _all,
      onSelected: (id) => onChanged(id == _all ? null : id),
      position: PopupMenuPosition.under,
      itemBuilder: (_) {
        final options =
            [
              for (final id in {for (final log in logs) log.profileId})
                ?profiles[id],
            ]..sort((left, right) {
              final byName = left.displayName.toLowerCase().compareTo(
                right.displayName.toLowerCase(),
              );
              return byName != 0
                  ? byName
                  : left.toolKey.compareTo(right.toolKey);
            });
        return [
          const PopupMenuItem(value: _all, child: Text('Todas las cuentas')),
          for (final profile in options)
            PopupMenuItem(
              value: profile.id,
              child: Row(
                children: [
                  _ProfileIcon(profile: profile, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      profile.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    profileProviderOrNull(profile.toolKey)?.displayName ?? '',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ];
      },
      child: _FilterField(
        icon: selected == null
            ? Icon(
                Icons.person_outline,
                size: 15,
                color: theme.colorScheme.onSurfaceVariant,
              )
            : _ProfileIcon(profile: selected, size: 15),
        label: value == null
            ? 'Todas las cuentas'
            : selected?.displayName ?? 'Cuenta no disponible',
        active: value != null,
      ),
    );
  }
}

class _StatusMenu extends StatelessWidget {
  const _StatusMenu({required this.value, required this.onChanged});

  final ActivityStatusFilter value;
  final ValueChanged<ActivityStatusFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = switch (value) {
      ActivityStatusFilter.running => 'En curso',
      ActivityStatusFilter.error => 'Con errores',
      ActivityStatusFilter.all => 'Todos los estados',
    };
    return PopupMenuButton<ActivityStatusFilter>(
      tooltip: 'Filtrar por estado',
      popUpAnimationStyle: appMenuAnimationStyle,
      initialValue: value,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: ActivityStatusFilter.all,
          child: Text('Todos los estados'),
        ),
        PopupMenuItem(
          value: ActivityStatusFilter.running,
          child: Text('En curso'),
        ),
        PopupMenuItem(
          value: ActivityStatusFilter.error,
          child: Text('Con errores'),
        ),
      ],
      child: _FilterField(
        icon: Icon(
          Icons.filter_list,
          size: 15,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        label: label,
        active: value != ActivityStatusFilter.all,
      ),
    );
  }
}

class _ProfileIcon extends StatelessWidget {
  const _ProfileIcon({required this.profile, required this.size});

  final Profile? profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final toolKey = profile?.toolKey;
    if (toolKey == null || profileProviderOrNull(toolKey) == null) {
      return Icon(
        Icons.terminal,
        size: size,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );
    }
    return ProfileProviderIcon(toolKey: toolKey, size: size);
  }
}

class _ActivityTimeline extends StatelessWidget {
  const _ActivityTimeline({
    required this.entries,
    required this.profiles,
    required this.expandedRounds,
    required this.onRoundToggled,
    required this.selectedId,
    required this.onSelected,
  });

  final List<ActivityEntry> entries;
  final Map<String, Profile> profiles;
  final Set<String> expandedRounds;
  final ValueChanged<String> onRoundToggled;
  final String? selectedId;
  final ValueChanged<ActivityLog> onSelected;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    void addLog(ActivityLog log, {bool nested = false}) => rows.add(
      _ActivityRow(
        key: ValueKey<String>(log.id),
        log: log,
        profile: profiles[log.profileId],
        nested: nested,
        selected: log.id == selectedId,
        onTap: () => onSelected(log),
      ),
    );
    for (final entry in entries) {
      switch (entry) {
        case ActivityLogEntry(:final log):
          addLog(log);
        case ActivityRoutineEntry(:final id, :final logs):
          final expanded = expandedRounds.contains(id);
          rows.add(
            _RoutineRow(
              key: ValueKey<String>(id),
              entry: entry,
              profiles: profiles,
              expanded: expanded,
              selected: !expanded && logs.any((log) => log.id == selectedId),
              onTap: () => onRoundToggled(id),
            ),
          );
          if (expanded) {
            for (final log in logs) {
              addLog(log, nested: true);
            }
          }
      }
    }
    final indexByKey = <Key, int>{
      for (var index = 0; index < rows.length; index++) rows[index].key!: index,
    };
    return ListView.builder(
      key: const PageStorageKey<String>('activity-timeline'),
      itemCount: rows.length,
      // Rows keep their identity when a newer log shifts them down, so a row
      // never animates into the state of a different log.
      findChildIndexCallback: (key) => indexByKey[key],
      // No entrance animation: rows scrolled into view appeared late.
      itemBuilder: (context, index) => rows[index],
    );
  }
}

/// Shared frame of every log row: selection, hover, height and time.
class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.semanticsLabel,
    required this.selected,
    required this.onTap,
    required this.leading,
    required this.content,
    required this.startedAt,
    this.nested = false,
    this.expanded,
  });

  final String semanticsLabel;
  final bool selected;
  final VoidCallback onTap;
  final Widget leading;
  final Widget content;
  final DateTime startedAt;
  final bool nested;
  final bool? expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      button: true,
      expanded: expanded,
      label: semanticsLabel,
      child: Material(
        color: selected
            ? theme.colorScheme.primary.withValues(alpha: .07)
            : nested
            ? theme.colorScheme.surfaceContainerLow
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.fromLTRB(nested ? 42 : 16, 6, 16, 6),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: selected
                      ? theme.colorScheme.primary
                      : Colors.transparent,
                  width: 2,
                ),
                bottom: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 11),
                Expanded(child: content),
                const SizedBox(width: 12),
                Tooltip(
                  message: formatDateTime(startedAt),
                  child: Text(
                    relativeTime(startedAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoutineRow extends StatelessWidget {
  const _RoutineRow({
    super.key,
    required this.entry,
    required this.profiles,
    required this.expanded,
    required this.selected,
    required this.onTap,
  });

  final ActivityRoutineEntry entry;
  final Map<String, Profile> profiles;
  final bool expanded;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final accounts = entry.profileCount;
    final title = accounts == 1
        ? '1 cuenta actualizada'
        : '$accounts cuentas actualizadas';
    final byTool = <String, Set<String>>{};
    for (final log in entry.logs) {
      final profile = profiles[log.profileId];
      if (profile == null) continue;
      byTool.putIfAbsent(profile.toolKey, () => {}).add(profile.id);
    }
    return _TimelineRow(
      semanticsLabel: title,
      selected: selected,
      expanded: expanded,
      onTap: onTap,
      startedAt: entry.logs.first.startedAt,
      leading: SizedBox(
        width: 20,
        child: Icon(
          expanded ? Icons.expand_less : Icons.expand_more,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      content: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          for (final provider in supportedProfileProviders)
            if (byTool[provider.toolKey] case final ids?) ...[
              const SizedBox(width: 12),
              ProfileProviderIcon(toolKey: provider.toolKey, size: 14),
              const SizedBox(width: 5),
              Text('${ids.length}', style: muted),
            ],
        ],
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    super.key,
    required this.log,
    required this.profile,
    required this.nested,
    required this.selected,
    required this.onTap,
  });

  final ActivityLog log;
  final Profile? profile;
  final bool nested;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = _statusVisual(theme, log.status);
    final failed = switch (log.status) {
      ActivityLogStatus.success || ActivityLogStatus.running => false,
      _ => true,
    };
    final summary = Text(
      log.summary,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleMedium,
    );
    // A failure is read for its reason; everything else for what was run.
    final reason = failed ? _failureReason(log, visual.label) : '';
    final detail = Text(
      reason.isEmpty ? log.command : reason,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: reason.isEmpty
          ? theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
            )
          : theme.textTheme.bodySmall?.copyWith(color: visual.color),
    );
    return _TimelineRow(
      semanticsLabel: '${visual.label}: ${log.summary}',
      selected: selected,
      nested: nested,
      onTap: onTap,
      startedAt: log.startedAt,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _StatusIcon(
            visual: visual,
            running: log.status == ActivityLogStatus.running,
          ),
          const SizedBox(width: 10),
          _ProfileIcon(profile: profile, size: 18),
        ],
      ),
      content: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [summary, const SizedBox(height: 2), detail],
            );
          }
          return Row(
            children: [
              // Fixed column: the details of every row line up.
              SizedBox(width: 250, child: summary),
              const SizedBox(width: 16),
              Expanded(child: detail),
            ],
          );
        },
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.visual, required this.running});

  final _LogStatusVisual visual;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: visual.color.withValues(alpha: .1),
        shape: BoxShape.circle,
      ),
      child: Icon(visual.icon, size: 13, color: visual.color),
    );
    if (!running) return icon;
    return icon
        .animate(onPlay: (controller) => controller.repeat())
        .rotate(duration: 1200.ms);
  }
}

class _LogInspector extends StatelessWidget {
  const _LogInspector({
    required this.log,
    required this.profile,
    this.sheet = false,
  });

  final ActivityLog? log;
  final Profile? profile;
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (log == null) return const SizedBox.shrink();
    final item = log!;
    final visual = _statusVisual(theme, item.status);
    final duration = _measuredDuration(item);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: sheet
            ? null
            : Border(left: BorderSide(color: theme.colorScheme.outline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, sheet ? 2 : 12, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 10),
                _StatusLabel(visual: visual),
                const SizedBox(width: 4),
                AppIconButton(
                  icon: Icons.content_copy_outlined,
                  tooltip: 'Copiar salida',
                  onPressed: () => _copyOutput(context, item),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: theme.colorScheme.outline),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    _MetaText(
                      icon: Icons.schedule_outlined,
                      value: formatDateTime(item.startedAt),
                    ),
                    if (duration != null)
                      _MetaText(
                        icon: Icons.timer_outlined,
                        value: _formatDuration(duration),
                      ),
                    if (item.profileId != null)
                      _MetaText(
                        icon: Icons.person_outline,
                        value: switch (profile) {
                          final profile? => [
                            profile.displayName,
                            ?profileProviderOrNull(
                              profile.toolKey,
                            )?.productName,
                          ].join(' · '),
                          null => 'Cuenta no disponible',
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  color: theme.colorScheme.surfaceContainer,
                  child: SelectableText(
                    '\$ ${item.command}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w400,
                      height: 1.45,
                      letterSpacing: 0,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 7),
            child: Row(
              children: [
                Text('SALIDA', style: theme.textTheme.labelSmall),
                const Spacer(),
                if (item.exitCode != null)
                  Text(
                    'Código ${item.exitCode}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: item.exitCode == 0
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              color: theme.colorScheme.surfaceContainerLowest,
              child: SingleChildScrollView(
                // Keyed by log: the output of another log starts at its top.
                key: ValueKey<String>('activity-output-${item.id}'),
                child: SelectableText(
                  item.output.isNotEmpty
                      ? item.output
                      : item.status == ActivityLogStatus.running
                      ? 'Esperando salida…'
                      : 'La operación no produjo salida.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    height: 1.55,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w400,
                    letterSpacing: 0,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _copyOutput(BuildContext context, ActivityLog item) async {
    await Clipboard.setData(
      ClipboardData(text: item.output.isEmpty ? item.command : item.output),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Salida copiada')));
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.visual});

  final _LogStatusVisual visual;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      StatusDot(color: visual.color, size: 7),
      const SizedBox(width: 6),
      Text(
        visual.label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: visual.color),
      ),
    ],
  );
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.icon, required this.value});

  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Text(
          value,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _LogStatusVisual {
  const _LogStatusVisual(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;
}

_LogStatusVisual _statusVisual(ThemeData theme, ActivityLogStatus status) =>
    switch (status) {
      ActivityLogStatus.success => const _LogStatusVisual(
        'Completado',
        Icons.check_rounded,
        Color(0xFF58E2AD),
      ),
      ActivityLogStatus.running => _LogStatusVisual(
        'En curso',
        Icons.sync_rounded,
        theme.colorScheme.tertiary,
      ),
      ActivityLogStatus.timeout => _LogStatusVisual(
        'Tiempo agotado',
        Icons.timer_off_outlined,
        theme.colorScheme.error,
      ),
      ActivityLogStatus.error || ActivityLogStatus.unknown => _LogStatusVisual(
        'Falló',
        Icons.close_rounded,
        theme.colorScheme.error,
      ),
    };

/// First line of a failure; tools that answer in JSON only show its error.
String _failureReason(ActivityLog log, String fallback) {
  final output = log.output.trim();
  if (!output.startsWith('{')) return output.split('\n').first;
  try {
    if (jsonDecode(output) case {
      'error': final String error,
    } when error.isNotEmpty) {
      return '$fallback: $error';
    }
  } on FormatException {
    // Truncated or mixed output: the status label is the readable part.
  }
  return fallback;
}

String _formatDuration(Duration duration) {
  final milliseconds = duration.inMilliseconds;
  if (milliseconds < 1000) return '$milliseconds ms';
  if (milliseconds < 60000) {
    final seconds = milliseconds / 1000;
    return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0)} s';
  }
  final minutes = duration.inMinutes;
  final seconds = duration.inSeconds.remainder(60);
  return seconds == 0 ? '$minutes min' : '$minutes min $seconds s';
}

Duration? _measuredDuration(ActivityLog log) {
  final completedAt = log.completedAt;
  if (completedAt == null ||
      log.output.startsWith('Proceso iniciado en una terminal separada.')) {
    return null;
  }
  final duration = completedAt.difference(log.startedAt);
  return duration > Duration.zero ? duration : null;
}
