import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nini_hub/core/widgets/app_primitives.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/profiles/presentation/profile_provider_icon.dart';
import 'package:nini_hub/features/workspaces/domain/workspace.dart';
import 'package:nini_hub/features/workspaces/presentation/controllers/workspace_controller.dart';
import 'package:nini_hub/features/workspaces/presentation/state/workspace_state.dart';
import 'package:nini_hub/features/workspaces/presentation/workspace_dialogs.dart';

final class LaunchProfileOption {
  const LaunchProfileOption({
    required this.id,
    required this.toolKey,
    required this.displayName,
    required this.subtitle,
    required this.canLaunch,
    required this.availablePercent,
  });

  final String id;
  final String toolKey;
  final String displayName;
  final String subtitle;
  final bool canLaunch;
  final double? availablePercent;
}

class LaunchAgentDialog extends StatefulWidget {
  const LaunchAgentDialog({
    required this.controller,
    required this.state,
    required this.profiles,
    required this.pickDirectory,
    required this.fallbackDirectory,
    required this.onProfileSelected,
    required this.initialProfileId,
    super.key,
  });

  final WorkspaceController controller;
  final WorkspaceState state;
  final List<LaunchProfileOption> profiles;
  final Future<String?> Function(String? initialDirectory) pickDirectory;
  final String fallbackDirectory;
  final ValueChanged<String> onProfileSelected;
  final String? initialProfileId;

  @override
  State<LaunchAgentDialog> createState() => _LaunchAgentDialogState();
}

class _LaunchAgentDialogState extends State<LaunchAgentDialog> {
  final workspaceSearchController = TextEditingController();
  final accountSearchController = TextEditingController();
  final accountSearchFocus = FocusNode();
  String accountQuery = '';
  String? toolFilter;
  _AccountSort accountSort = _AccountSort.availability;
  String? workspaceId;
  String? profileId;
  String workspaceQuery = '';
  bool selectCurrentAfterMutation = false;

  WorkspaceController get controller => widget.controller;
  WorkspaceState get workspaceState => widget.state;

  @override
  void initState() {
    super.initState();
    workspaceId = workspaceState.currentWorkspaceId;
    for (final profile in widget.profiles) {
      if (profile.id == widget.initialProfileId && profile.canLaunch) {
        profileId = profile.id;
        return;
      }
    }
    _selectFirstVisibleProfile();
  }

  @override
  void didUpdateWidget(covariant LaunchAgentDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (selectCurrentAfterMutation && widget.state.currentWorkspaceId != null) {
      workspaceId = widget.state.currentWorkspaceId;
      selectCurrentAfterMutation = false;
    } else if (workspaceId != null && selectedWorkspace == null) {
      workspaceId = null;
    }
  }

  Workspace? get selectedWorkspace {
    for (final workspace in workspaceState.workspaces) {
      if (workspace.id == workspaceId) return workspace;
    }
    return null;
  }

  LaunchProfileOption? get selectedProfile {
    for (final profile in widget.profiles) {
      if (profile.id == profileId) return profile;
    }
    return null;
  }

  List<Workspace> get visibleWorkspaces {
    final query = workspaceQuery.trim().toLowerCase();
    if (query.isEmpty) return workspaceState.workspaces;
    return workspaceState.workspaces
        .where(
          (workspace) =>
              workspace.name.toLowerCase().contains(query) ||
              workspace.path.toLowerCase().contains(query),
        )
        .toList();
  }

  /// Accounts matching the search and the tool filter, in the chosen order.
  /// Those that cannot be launched always go last.
  List<LaunchProfileOption> get visibleProfiles {
    final query = accountQuery.trim().toLowerCase();
    return widget.profiles
        .where(
          (profile) =>
              (toolFilter == null || profile.toolKey == toolFilter) &&
              (query.isEmpty ||
                  profile.displayName.toLowerCase().contains(query) ||
                  profile.subtitle.toLowerCase().contains(query)),
        )
        .toList()
      ..sort((left, right) {
        if (left.canLaunch != right.canLaunch) return left.canLaunch ? -1 : 1;
        if (accountSort == _AccountSort.availability) {
          final availability = (right.availablePercent ?? -1).compareTo(
            left.availablePercent ?? -1,
          );
          if (availability != 0) return availability;
        }
        final name = left.displayName.toLowerCase().compareTo(
          right.displayName.toLowerCase(),
        );
        if (name != 0) return name;
        return left.id.compareTo(right.id);
      });
  }

  void _selectFirstVisibleProfile() {
    profileId = null;
    for (final profile in visibleProfiles) {
      if (profile.canLaunch) {
        profileId = profile.id;
        return;
      }
    }
  }

  /// Applies a search or filter change. The selection never stays on an
  /// account that is no longer listed: Enter would launch something unseen.
  void _filterProfiles(VoidCallback change) {
    setState(() {
      change();
      if (!visibleProfiles.any((profile) => profile.id == profileId)) {
        _selectFirstVisibleProfile();
      }
    });
  }

  void _clearAccountSearch() {
    accountSearchController.clear();
    _filterProfiles(() => accountQuery = '');
  }

  void _moveProfile(int step) {
    final ids = [
      for (final profile in visibleProfiles)
        if (profile.canLaunch) profile.id,
    ];
    final next = _nextId(ids, profileId, step);
    if (next != null) setState(() => profileId = next);
  }

  void _moveWorkspace(int step) {
    final ids = [for (final workspace in visibleWorkspaces) workspace.id];
    final next = _nextId(ids, workspaceId, step);
    if (next != null) setState(() => workspaceId = next);
  }

  static String? _nextId(List<String> ids, String? current, int step) {
    if (ids.isEmpty) return null;
    final index = current == null ? -1 : ids.indexOf(current);
    if (index < 0) return step > 0 ? ids.first : ids.last;
    return ids[(index + step).clamp(0, ids.length - 1)];
  }

  void _searchWorkspaces(String value) {
    setState(() {
      workspaceQuery = value;
      final selected = selectedWorkspace;
      if (selected != null && !visibleWorkspaces.contains(selected)) {
        workspaceId = null;
      }
    });
  }

  void _clearWorkspaceSearch() {
    workspaceSearchController.clear();
    setState(() => workspaceQuery = '');
  }

  Future<void> _addWorkspace() async {
    if (workspaceState.isBusy) return;
    final path = await widget.pickDirectory(
      workspaceState.currentWorkspace?.path ?? widget.fallbackDirectory,
    );
    if (path == null || !mounted) return;
    final added = await controller.add(path);
    if (!added || !mounted) return;
    workspaceSearchController.clear();
    setState(() {
      workspaceQuery = '';
      selectCurrentAfterMutation = true;
    });
  }

  Future<void> _renameWorkspace(Workspace workspace) async {
    if (workspaceState.isBusy) return;
    await renameWorkspace(context, controller, workspace);
    if (!mounted) return;
    final selected = selectedWorkspace;
    if (selected != null && !visibleWorkspaces.contains(selected)) {
      setState(() => workspaceId = null);
    }
  }

  Future<void> _removeWorkspace(Workspace workspace) async {
    if (workspaceState.isBusy) return;
    await forgetWorkspace(context, controller, workspace);
    if (mounted && selectedWorkspace == null) setState(() {});
  }

  Future<void> _launch() async {
    final workspace = selectedWorkspace;
    final profile = selectedProfile;
    if (workspace == null || profile == null || workspaceState.isBusy) return;
    widget.onProfileSelected(profile.id);
    final launched = await controller.launch(
      profileId: profile.id,
      workspaceId: workspace.id,
    );
    if (launched && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    workspaceSearchController.dispose();
    accountSearchController.dispose();
    accountSearchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final width = viewport.width * .84;
    final height = viewport.height * .68;
    final launching = workspaceState.isLaunching;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _launch,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            accountSearchFocus.requestFocus,
      },
      child: _dialog(context, viewport, width, height, launching),
    );
  }

  Widget _dialog(
    BuildContext context,
    Size viewport,
    double width,
    double height,
    bool launching,
  ) {
    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: viewport.width * .04,
        vertical: viewport.height * .04,
      ),
      constraints: BoxConstraints(maxWidth: viewport.width * .92),
      title: Row(
        children: [
          const Icon(Icons.terminal_rounded, size: 20),
          const SizedBox(width: 9),
          const Expanded(child: Text('Lanzar agente')),
          AppIconButton(
            icon: Icons.close,
            tooltip: 'Cerrar',
            onPressed: launching ? null : () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: width,
        height: height,
        child: Column(
          children: [
            if (workspaceState.errorMessage != null) ...[
              _LaunchFailureBand(
                message: workspaceState.errorMessage!,
                onDismiss: controller.clearFailure,
              ),
              const SizedBox(height: 8),
            ],
            Expanded(child: _pickers(height)),
            const SizedBox(height: 10),
            _LaunchSummary(
              workspace: selectedWorkspace,
              profile: selectedProfile,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: launching ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed:
              selectedWorkspace == null ||
                  selectedProfile == null ||
                  workspaceState.isBusy
              ? null
              : _launch,
          icon: launching
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.terminal_rounded, size: 17),
          label: const Text('Lanzar agente'),
        ),
      ],
    );
  }

  Widget _pickers(double height) => LayoutBuilder(
    builder: (context, constraints) {
      final useColumns = constraints.maxWidth >= 640;
      final workspacePanel = _WorkspacePickerPanel(
        key: const Key('launch-workspace-panel'),
        workspaces: visibleWorkspaces,
        hasWorkspaceHistory: workspaceState.workspaces.isNotEmpty,
        selectedId: workspaceId,
        searchController: workspaceSearchController,
        query: workspaceQuery,
        onSelected: (value) => setState(() => workspaceId = value.id),
        onSearch: _searchWorkspaces,
        onClearSearch: _clearWorkspaceSearch,
        onMove: _moveWorkspace,
        onSubmit: _launch,
        onAdd: _addWorkspace,
        onRename: _renameWorkspace,
        onRemove: _removeWorkspace,
      );
      final accountPanel = _AccountPickerPanel(
        key: const Key('launch-account-panel'),
        profiles: visibleProfiles,
        allProfiles: widget.profiles,
        selectedId: profileId,
        searchController: accountSearchController,
        searchFocus: accountSearchFocus,
        query: accountQuery,
        toolFilter: toolFilter,
        sort: accountSort,
        onSelected: (value) => setState(() => profileId = value.id),
        onSearch: (value) => _filterProfiles(() => accountQuery = value),
        onClearSearch: _clearAccountSearch,
        onToolFilter: (value) => _filterProfiles(() => toolFilter = value),
        onSort: (value) => setState(() => accountSort = value),
        onMove: _moveProfile,
        onSubmit: _launch,
      );

      if (useColumns) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: workspacePanel),
            const SizedBox(width: 12),
            Expanded(child: accountPanel),
          ],
        );
      }

      final workspaceHeight = (height * .36).clamp(150.0, 240.0);
      return Column(
        children: [
          SizedBox(height: workspaceHeight, child: workspacePanel),
          const SizedBox(height: 12),
          Expanded(child: accountPanel),
        ],
      );
    },
  );
}

class _LaunchFailureBand extends StatelessWidget {
  const _LaunchFailureBand({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('launch-failure'),
        padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
        decoration: BoxDecoration(
          color: theme.colorScheme.error.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: theme.colorScheme.error.withValues(alpha: .5),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 16, color: theme.colorScheme.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            AppIconButton(
              icon: Icons.close,
              tooltip: 'Ocultar aviso',
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspacePickerPanel extends StatelessWidget {
  const _WorkspacePickerPanel({
    required this.workspaces,
    required this.hasWorkspaceHistory,
    required this.selectedId,
    required this.searchController,
    required this.query,
    required this.onSelected,
    required this.onSearch,
    required this.onClearSearch,
    required this.onMove,
    required this.onSubmit,
    required this.onAdd,
    required this.onRename,
    required this.onRemove,
    super.key,
  });

  final List<Workspace> workspaces;
  final bool hasWorkspaceHistory;
  final String? selectedId;
  final TextEditingController searchController;
  final String query;
  final ValueChanged<Workspace> onSelected;
  final ValueChanged<String> onSearch;
  final VoidCallback onClearSearch;
  final ValueChanged<int> onMove;
  final VoidCallback onSubmit;
  final VoidCallback onAdd;
  final ValueChanged<Workspace> onRename;
  final ValueChanged<Workspace> onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outline),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Workspaces',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                AppIconButton(
                  icon: Icons.create_new_folder_outlined,
                  tooltip: 'Añadir workspace',
                  onPressed: onAdd,
                ),
                const SizedBox(width: 3),
              ],
            ),
          ),
          _PickerSearchField(
            fieldKey: const Key('launch-workspace-search'),
            controller: searchController,
            hintText: 'Buscar por nombre o ruta',
            query: query,
            onChanged: onSearch,
            onClear: onClearSearch,
            onMove: onMove,
            onSubmit: onSubmit,
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: theme.colorScheme.outline),
          Expanded(
            child: workspaces.isEmpty
                ? Center(
                    child: Text(
                      hasWorkspaceHistory
                          ? 'Sin coincidencias'
                          : 'Sin workspaces guardados',
                    ),
                  )
                : ListView.separated(
                    key: const Key('launch-workspace-list'),
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    itemCount: workspaces.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final workspace = workspaces[index];
                      final selected = workspace.id == selectedId;
                      return _PickerRow(
                        selected: selected,
                        onTap: () => onSelected(workspace),
                        leading: Icon(
                          selected ? Icons.folder : Icons.folder_outlined,
                          size: 18,
                        ),
                        title: workspace.name,
                        subtitle: workspace.path,
                        action: SizedBox(
                          width: 30,
                          height: 30,
                          child: PopupMenuButton<String>(
                            tooltip: 'Administrar workspace',
                            popUpAnimationStyle: appMenuAnimationStyle,
                            icon: const Icon(Icons.more_vert, size: 16),
                            padding: EdgeInsets.zero,
                            position: PopupMenuPosition.under,
                            onSelected: (value) {
                              if (value == 'rename') {
                                onRename(workspace);
                              } else if (value == 'remove') {
                                onRemove(workspace);
                              }
                            },
                            itemBuilder: (context) => const [
                              PopupMenuItem(
                                value: 'rename',
                                child: Text('Renombrar'),
                              ),
                              PopupMenuItem(
                                value: 'remove',
                                child: Text('Quitar del historial'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _AccountPickerPanel extends StatefulWidget {
  const _AccountPickerPanel({
    required this.profiles,
    required this.allProfiles,
    required this.selectedId,
    required this.searchController,
    required this.searchFocus,
    required this.query,
    required this.toolFilter,
    required this.sort,
    required this.onSelected,
    required this.onSearch,
    required this.onClearSearch,
    required this.onToolFilter,
    required this.onSort,
    required this.onMove,
    required this.onSubmit,
    super.key,
  });

  /// Accounts to list, already filtered and sorted.
  final List<LaunchProfileOption> profiles;
  final List<LaunchProfileOption> allProfiles;
  final String? selectedId;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final String query;
  final String? toolFilter;
  final _AccountSort sort;
  final ValueChanged<LaunchProfileOption> onSelected;
  final ValueChanged<String> onSearch;
  final VoidCallback onClearSearch;
  final ValueChanged<String?> onToolFilter;
  final ValueChanged<_AccountSort> onSort;
  final ValueChanged<int> onMove;
  final VoidCallback onSubmit;

  @override
  State<_AccountPickerPanel> createState() => _AccountPickerPanelState();
}

enum _AccountSort { name, availability }

class _AccountPickerPanelState extends State<_AccountPickerPanel> {
  static const listPadding = 5.0;

  final scrollController = ScrollController();
  String? scrolledSelectionId;

  @override
  void didUpdateWidget(covariant _AccountPickerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The caller passes a new list on every account snapshot. Only a change
    // the user made, or in which accounts exist, may bring the selection back
    // into view; otherwise the list would scroll by itself while browsing it.
    if (oldWidget.query != widget.query ||
        oldWidget.toolFilter != widget.toolFilter ||
        oldWidget.sort != widget.sort ||
        !_sameProfileIds(oldWidget.allProfiles, widget.allProfiles)) {
      scrolledSelectionId = null;
    }
  }

  static bool _sameProfileIds(
    List<LaunchProfileOption> previous,
    List<LaunchProfileOption> current,
  ) {
    if (identical(previous, current)) return true;
    if (previous.length != current.length) return false;
    for (var index = 0; index < current.length; index++) {
      if (previous[index].id != current[index].id) return false;
    }
    return true;
  }

  void _scrollToSelection(double itemExtent) {
    final selectedId = widget.selectedId;
    if (selectedId == null || scrolledSelectionId == selectedId) return;
    final index = widget.profiles.indexWhere(
      (profile) => profile.id == selectedId,
    );
    if (index < 0) return;
    scrolledSelectionId = selectedId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.selectedId != selectedId ||
          !scrollController.hasClients) {
        return;
      }
      final position = scrollController.position;
      final itemStart = listPadding + index * itemExtent;
      final itemEnd = itemStart + itemExtent;
      final viewportStart = position.pixels;
      final viewportEnd = viewportStart + position.viewportDimension;
      if (itemStart >= viewportStart && itemEnd <= viewportEnd) return;
      final centered =
          itemStart - (position.viewportDimension - itemExtent) / 2;
      final target = centered
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final itemExtent = _PickerRow.heightOf(context);
    _scrollToSelection(itemExtent);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outline),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Cuenta para lanzar',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                SizedBox(
                  width: 34,
                  height: 34,
                  child: PopupMenuButton<_AccountSort>(
                    tooltip: 'Ordenar cuentas',
                    popUpAnimationStyle: appMenuAnimationStyle,
                    initialValue: widget.sort,
                    icon: Icon(
                      widget.sort == _AccountSort.name
                          ? Icons.sort_by_alpha
                          : Icons.percent,
                      size: 17,
                    ),
                    padding: EdgeInsets.zero,
                    position: PopupMenuPosition.under,
                    onSelected: widget.onSort,
                    itemBuilder: (context) => [
                      CheckedPopupMenuItem(
                        value: _AccountSort.availability,
                        checked: widget.sort == _AccountSort.availability,
                        child: const Text('Disponibilidad'),
                      ),
                      CheckedPopupMenuItem(
                        value: _AccountSort.name,
                        checked: widget.sort == _AccountSort.name,
                        child: const Text('Nombre (A-Z)'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 5),
              ],
            ),
          ),
          _PickerSearchField(
            fieldKey: const Key('launch-account-search'),
            controller: widget.searchController,
            focusNode: widget.searchFocus,
            autofocus: true,
            hintText: 'Buscar por cuenta o correo',
            query: widget.query,
            onChanged: widget.onSearch,
            onClear: widget.onClearSearch,
            onMove: widget.onMove,
            onSubmit: widget.onSubmit,
          ),
          _ToolFilterBar(
            profiles: widget.allProfiles,
            selected: widget.toolFilter,
            onSelected: widget.onToolFilter,
          ),
          Divider(height: 1, color: theme.colorScheme.outline),
          Expanded(
            child: widget.profiles.isEmpty
                ? Center(
                    child: Text(
                      widget.allProfiles.isEmpty
                          ? 'Sin cuentas disponibles'
                          : 'Sin coincidencias',
                    ),
                  )
                : ListView.builder(
                    key: const Key('launch-account-list'),
                    controller: scrollController,
                    padding: const EdgeInsets.symmetric(vertical: listPadding),
                    itemExtent: itemExtent,
                    itemCount: widget.profiles.length,
                    itemBuilder: (context, index) {
                      final profile = widget.profiles[index];
                      // The key sits on the item root so a reordered item
                      // keeps its state instead of being rebuilt.
                      return Opacity(
                        key: ValueKey('launch-account-${profile.id}'),
                        opacity: profile.canLaunch ? 1 : .46,
                        child: _PickerRow(
                          selected: profile.id == widget.selectedId,
                          onTap: profile.canLaunch
                              ? () => widget.onSelected(profile)
                              : null,
                          leading: ProfileProviderIcon(
                            toolKey: profile.toolKey,
                            size: 24,
                          ),
                          title: profile.displayName,
                          subtitle: profile.subtitle,
                          trailing: _LaunchAvailability(profile: profile),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Narrows the accounts to one tool. Tools without accounts are left out.
class _ToolFilterBar extends StatelessWidget {
  const _ToolFilterBar({
    required this.profiles,
    required this.selected,
    required this.onSelected,
  });

  final List<LaunchProfileOption> profiles;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final profile in profiles) {
      counts.update(profile.toolKey, (count) => count + 1, ifAbsent: () => 1);
    }
    if (counts.length < 2) return const SizedBox(height: 8);
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Row(
          children: [
            _ToolFilterButton(
              key: const Key('launch-tool-all'),
              tooltip: 'Mostrar todas las cuentas',
              count: profiles.length,
              leading: Text(
                'Todas',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              selected: selected == null,
              onTap: () => onSelected(null),
            ),
            for (final provider in supportedProfileProviders)
              if (counts[provider.toolKey] case final count?) ...[
                const SizedBox(width: 6),
                _ToolFilterButton(
                  key: ValueKey('launch-tool-${provider.toolKey}'),
                  tooltip: 'Mostrar solo ${provider.productName}',
                  count: count,
                  leading: ProfileProviderIcon(
                    toolKey: provider.toolKey,
                    size: 16,
                  ),
                  selected: selected == provider.toolKey,
                  onTap: () => onSelected(
                    selected == provider.toolKey ? null : provider.toolKey,
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _ToolFilterButton extends StatelessWidget {
  const _ToolFilterButton({
    required this.tooltip,
    required this.count,
    required this.leading,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String tooltip;
  final int count;
  final Widget leading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: .12)
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 7),
                  Text(
                    '$count',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Search field that also drives its list: arrows move the selection and Enter
/// launches, so the keyboard never has to leave it.
class _PickerSearchField extends StatelessWidget {
  const _PickerSearchField({
    required this.fieldKey,
    required this.controller,
    required this.hintText,
    required this.query,
    required this.onChanged,
    required this.onClear,
    required this.onMove,
    required this.onSubmit,
    this.focusNode,
    this.autofocus = false,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String hintText;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<int> onMove;
  final VoidCallback onSubmit;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => onMove(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => onMove(-1),
      },
      child: TextField(
        key: fieldKey,
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        onChanged: onChanged,
        // Keeps the focus here when the launch fails and the dialog stays.
        onEditingComplete: () {},
        onSubmitted: (_) => onSubmit(),
        decoration: InputDecoration(
          hintText: hintText,
          prefixIcon: const Icon(Icons.search, size: 15),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Limpiar búsqueda',
                  onPressed: onClear,
                  icon: const Icon(Icons.close, size: 15),
                ),
        ),
      ),
    ),
  );
}

/// Says exactly what the launch button will open, next to the keys for it.
class _LaunchSummary extends StatelessWidget {
  const _LaunchSummary({required this.workspace, required this.profile});

  final Workspace? workspace;
  final LaunchProfileOption? profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final workspace = this.workspace;
    final profile = this.profile;
    final ready = workspace != null && profile != null;
    return Row(
      children: [
        Expanded(
          child: Text(
            ready
                // Several tools often share the account name.
                ? 'Se abrirá ${profile.displayName} '
                      '(${profileProvider(profile.toolKey).productName}) '
                      'en ${workspace.name}'
                : workspace == null
                ? 'Elige un workspace para continuar'
                : 'Elige una cuenta para continuar',
            key: const Key('launch-summary'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: ready
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 12),
        for (final icon in const [Icons.arrow_upward, Icons.arrow_downward])
          Icon(icon, size: 12, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          'elegir · Enter lanzar',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.selected,
    required this.onTap,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.action,
    this.trailing,
  });

  /// Fits the two lines of text at any text scale.
  static double heightOf(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle? style) =>
        scaler.scale(style?.fontSize ?? 12) * (style?.height ?? 1.4);
    return 24 + line(text.labelLarge) + line(text.labelSmall);
  }

  final bool selected;
  final VoidCallback? onTap;
  final Widget leading;
  final String title;
  final String subtitle;
  final Widget? action;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Material(
        color: selected
            ? theme.colorScheme.primary.withValues(alpha: .09)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(5),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            height: heightOf(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (trailing != null) ...[
                    trailing!,
                    const SizedBox(width: 10),
                  ],
                  if (action != null) ...[action!, const SizedBox(width: 3)],
                  Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 17,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LaunchAvailability extends StatelessWidget {
  const _LaunchAvailability({required this.profile});

  final LaunchProfileOption profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remaining = profile.availablePercent;
    final color = remaining == null
        ? theme.colorScheme.onSurfaceVariant
        : remaining <= 10
        ? theme.colorScheme.error
        : remaining <= 25
        ? theme.colorScheme.tertiary
        : theme.colorScheme.primary;
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(92),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            remaining == null
                ? 'Sin porcentaje'
                : '${remaining.toStringAsFixed(0)}% disponible',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          TweenAnimationBuilder<double>(
            tween: Tween(
              begin: 0,
              end: remaining == null ? 0 : remaining / 100,
            ),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            builder: (context, value, _) => LinearProgressIndicator(
              key: ValueKey('launch-account-availability-${profile.id}'),
              value: value,
              minHeight: 4,
              borderRadius: BorderRadius.circular(3),
              color: color,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
        ],
      ),
    );
  }
}
