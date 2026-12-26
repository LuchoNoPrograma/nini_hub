import 'package:nini_hub/features/heartbeat/domain/heartbeat_daily_schedule.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nini_hub/core/theme/app_theme.dart';
import 'package:nini_hub/features/settings/domain/app_preferences.dart';
import 'package:nini_hub/features/settings/presentation/controllers/settings_controller.dart';
import 'package:nini_hub/features/settings/presentation/state/settings_state.dart';

Future<bool> showSettingsDialog(
  BuildContext context,
  NotifierProvider<SettingsController, SettingsState> provider,
) async {
  // A failure from an earlier attempt must not greet the user when the dialog
  // is opened again.
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(provider.notifier).clearFailure();
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _SettingsDialog(provider: provider),
      ) ??
      false;
}

/// Failure shown above the sections, so it stays visible in any of them when
/// "Guardar" is pressed.
class _SettingsFailureBand extends StatelessWidget {
  const _SettingsFailureBand({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('settings-failure'),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: colors.error.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: colors.error.withValues(alpha: .5)),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 16, color: colors.error),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }
}

enum _SettingsSection {
  appearance('Apariencia', Icons.palette_outlined),
  queries('Consultas', Icons.speed_outlined),
  cycles('Ciclos', Icons.schedule_outlined),
  terminal('Terminal', Icons.terminal_rounded),
  multiCli('Multi-CLI', Icons.folder_copy_outlined);

  const _SettingsSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _SettingsDialog extends ConsumerStatefulWidget {
  const _SettingsDialog({required this.provider});

  final NotifierProvider<SettingsController, SettingsState> provider;

  @override
  ConsumerState<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends ConsumerState<_SettingsDialog> {
  late String theme;
  late String accent;
  late double fontScale;
  late String fontFamily;
  late double concurrency;
  late double timeout;
  late bool compact;
  late bool weeklyKeepAlive;
  late bool keepTerminalOpenAfterExit;
  late bool spendExpiringResets;
  final root = TextEditingController();
  final heartbeatTimes = TextEditingController();
  final heartbeatInterval = TextEditingController();
  late Set<int> heartbeatDays;
  late bool repeatHeartbeat;
  String? scheduleError;
  _SettingsSection section = _SettingsSection.appearance;

  @override
  void initState() {
    super.initState();
    final preferences = ref.read(widget.provider).preferences;
    theme = preferences.theme;
    accent = preferences.accent;
    fontScale = preferences.fontScale;
    fontFamily = preferences.fontFamily;
    concurrency = preferences.concurrency.toDouble();
    timeout = preferences.timeoutSeconds.toDouble();
    compact = preferences.compactCards;
    weeklyKeepAlive = preferences.weeklyKeepAliveEnabled;
    keepTerminalOpenAfterExit = preferences.keepTerminalOpenAfterExit;
    spendExpiringResets = preferences.spendExpiringResets;
    root.text = preferences.profilesRoot;
    final schedule = preferences.heartbeatSchedule;
    heartbeatTimes.text = schedule.slots
        .map(
          (minute) =>
              '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}',
        )
        .join(', ');
    heartbeatDays = schedule.weekdays.toSet();
    repeatHeartbeat = schedule.intervalMinutes != null;
    heartbeatInterval.text = '${schedule.intervalMinutes ?? 300}';
  }

  @override
  void dispose() {
    root.dispose();
    heartbeatTimes.dispose();
    heartbeatInterval.dispose();
    super.dispose();
  }

  Future<void> save() async {
    HeartbeatDailySchedule schedule;
    try {
      final minutes = <int>[];
      if (!repeatHeartbeat) {
        for (final raw in heartbeatTimes.text.split(',')) {
          final value = raw.trim();
          if (!RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
            throw const FormatException(
              'Escribe horas como 07:00, 12:30, 17:00.',
            );
          }
          final parts = value.split(':').map(int.parse).toList();
          minutes.add(parts[0] * 60 + parts[1]);
        }
      }
      final interval = repeatHeartbeat
          ? int.tryParse(heartbeatInterval.text.trim())
          : null;
      if (repeatHeartbeat && interval == null) {
        throw const FormatException('Escribe un intervalo en minutos.');
      }
      schedule = HeartbeatDailySchedule(
        minutes: minutes,
        weekdays: heartbeatDays.toList(),
        intervalMinutes: interval,
      ).normalized();
    } catch (error) {
      setState(() {
        scheduleError = error is FormatException
            ? error.message
            : error is ArgumentError
            ? '${error.message}'
            : 'Revisa la programación.';
        // The message sits next to the schedule, so take the user there.
        section = _SettingsSection.cycles;
      });
      return;
    }
    setState(() => scheduleError = null);
    final saved = await ref
        .read(widget.provider.notifier)
        .save(
          AppPreferences(
            theme: theme,
            accent: accent,
            fontScale: fontScale,
            fontFamily: fontFamily,
            concurrency: concurrency.round(),
            timeoutSeconds: timeout.round(),
            compactCards: compact,
            weeklyKeepAliveEnabled: weeklyKeepAlive,
            keepTerminalOpenAfterExit: keepTerminalOpenAfterExit,
            spendExpiringResets: spendExpiringResets,
            profilesRoot: root.text,
            heartbeatSchedule: schedule,
          ),
        );
    if (mounted && saved) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final settingsState = ref.watch(widget.provider);
    final saving = settingsState.isSaving;
    final syncingMcp = settingsState.isSyncingMcp;
    final busy = settingsState.isBusy;
    final error = settingsState.errorMessage;
    final statusMessage = settingsState.statusMessage;
    final colors = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);
    final wide = viewport.width >= 680;
    return AlertDialog(
      title: const Text('Configuración'),
      content: SizedBox(
        width: 740,
        // A fixed height keeps the dialog still when changing section.
        height: (viewport.height * .66).clamp(260.0, 470.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) _SettingsFailureBand(message: error),
            if (!wide) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: _navigation()),
              ),
              const Divider(height: 17),
            ],
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide) ...[
                    SizedBox(
                      width: 168,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _navigation(),
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 33),
                  ],
                  Expanded(
                    child: SingleChildScrollView(
                      // Each section starts at its own top.
                      key: ValueKey(section),
                      // The top gap leaves room for a floating field label.
                      padding: const EdgeInsets.fromLTRB(0, 6, 10, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: switch (section) {
                          _SettingsSection.appearance => _appearance(busy),
                          _SettingsSection.queries => _queries(),
                          _SettingsSection.cycles => _cycles(busy, colors),
                          _SettingsSection.terminal => _terminal(),
                          _SettingsSection.multiCli => _multiCli(
                            busy,
                            syncingMcp,
                            statusMessage,
                            colors,
                          ),
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: busy ? null : save,
          icon: saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined, size: 18),
          label: const Text('Guardar'),
        ),
      ],
    );
  }

  Future<void> syncMcp() async {
    await ref.read(widget.provider.notifier).syncMcp(profilesRoot: root.text);
  }

  List<Widget> _navigation() => [
    for (final item in _SettingsSection.values)
      _SectionButton(
        key: ValueKey('settings-section-${item.name}'),
        section: item,
        selected: item == section,
        onTap: () => setState(() => section = item),
      ),
  ];

  List<Widget> _appearance(bool saving) => [
    const _FieldLabel('Tema'),
    SegmentedButton<String>(
      key: const Key('settings-theme'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: 'dark',
          icon: Icon(Icons.dark_mode_outlined, size: 16),
          label: Text('Oscuro'),
        ),
        ButtonSegment(
          value: 'light',
          icon: Icon(Icons.light_mode_outlined, size: 16),
          label: Text('Claro'),
        ),
        ButtonSegment(
          value: 'system',
          icon: Icon(Icons.desktop_windows_outlined, size: 16),
          label: Text('Sistema'),
        ),
      ],
      selected: {theme},
      onSelectionChanged: (value) => setState(() => theme = value.single),
    ),
    const SizedBox(height: 18),
    Row(
      children: [
        const Expanded(child: _FieldLabel('Color de énfasis', gap: 0)),
        for (final (name, color) in const [
          ('cyan', AppTheme.cyan),
          ('mint', AppTheme.mint),
          ('amber', AppTheme.amber),
        ]) ...[
          const SizedBox(width: 10),
          _AccentButton(
            name: name,
            color: color,
            selected: accent == name,
            onTap: () => setState(() => accent = name),
          ),
        ],
      ],
    ),
    const SizedBox(height: 18),
    DropdownButtonFormField<String>(
      initialValue: fontFamily,
      decoration: const InputDecoration(labelText: 'Tipografía'),
      items: const [
        DropdownMenuItem(value: 'system', child: Text('Sistema')),
        DropdownMenuItem(value: 'ubuntu', child: Text('Ubuntu')),
        DropdownMenuItem(value: 'noto', child: Text('Noto Sans')),
      ],
      onChanged: (value) => setState(() => fontFamily = value ?? 'system'),
    ),
    const SizedBox(height: 16),
    _SliderSetting(
      sliderKey: const ValueKey('settings-font-scale'),
      title: 'Tamaño del texto',
      valueLabel: '${(fontScale * 100).round()}%',
      value: fontScale,
      min: .8,
      max: 1.2,
      divisions: 8,
      onChanged: saving ? null : (value) => setState(() => fontScale = value),
    ),
    _TypographyPreview(
      theme: theme,
      accent: accent,
      fontScale: fontScale,
      fontFamily: fontFamily,
    ),
    const SizedBox(height: 10),
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      value: compact,
      onChanged: (value) => setState(() => compact = value),
      title: const Text('Tarjetas compactas'),
      subtitle: const Text('Muestra menos ventanas por cuenta.'),
    ),
  ];

  List<Widget> _queries() => [
    _SliderSetting(
      title: 'Cuentas en paralelo',
      description: 'Cuántas cuentas se consultan a la vez.',
      valueLabel: '${concurrency.round()}',
      value: concurrency,
      min: 1,
      max: 6,
      divisions: 5,
      onChanged: (value) => setState(() => concurrency = value),
    ),
    const SizedBox(height: 14),
    _SliderSetting(
      title: 'Tiempo máximo por petición',
      description: 'Pasado ese tiempo, la consulta se da por fallida.',
      valueLabel: '${timeout.round()} s',
      value: timeout,
      min: 5,
      max: 60,
      divisions: 11,
      onChanged: (value) => setState(() => timeout = value),
    ),
  ];

  List<Widget> _cycles(bool saving, ColorScheme colors) => [
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      value: weeklyKeepAlive,
      onChanged: (value) => setState(() => weeklyKeepAlive = value),
      title: const Text('Iniciar ciclos automáticamente'),
      subtitle: const Text(
        'Para Codex, Claude y Antigravity, en los horarios de abajo y cuando '
        'se detecta un reinicio. Mantén Nini Hub abierto.',
      ),
    ),
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      value: spendExpiringResets,
      onChanged: (value) => setState(() => spendExpiringResets = value),
      title: const Text('Usar resets por vencer'),
      subtitle: const Text(
        'En ChatGPT, gasta cada reset 15 minutos antes de que venza si la '
        'cuenta tiene consumo. Mantén Nini Hub abierto.',
      ),
    ),
    const SizedBox(height: 16),
    const _FieldLabel('Días'),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (index, label) in const [
          'Lun',
          'Mar',
          'Mié',
          'Jue',
          'Vie',
          'Sáb',
          'Dom',
        ].indexed)
          FilterChip(
            label: Text(label),
            showCheckmark: false,
            selected: heartbeatDays.contains(index + 1),
            onSelected: saving
                ? null
                : (selected) => setState(() {
                    scheduleError = null;
                    selected
                        ? heartbeatDays.add(index + 1)
                        : heartbeatDays.remove(index + 1);
                  }),
          ),
      ],
    ),
    const SizedBox(height: 18),
    const _FieldLabel('Frecuencia, en hora local'),
    SegmentedButton<bool>(
      key: const Key('heartbeat-frequency'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: false, label: Text('A horas específicas')),
        ButtonSegment(value: true, label: Text('Repetir por intervalo')),
      ],
      selected: {repeatHeartbeat},
      onSelectionChanged: saving
          ? null
          : (value) => setState(() {
              scheduleError = null;
              repeatHeartbeat = value.single;
            }),
    ),
    const SizedBox(height: 14),
    if (repeatHeartbeat)
      TextField(
        key: const Key('heartbeat-interval'),
        controller: heartbeatInterval,
        enabled: !saving,
        keyboardType: TextInputType.number,
        onChanged: _clearScheduleError,
        decoration: const InputDecoration(
          labelText: 'Intervalo en minutos',
          helperText:
              'De 15 a 1440 minutos, desde las 00:00 de cada día elegido.',
        ),
      )
    else
      TextField(
        key: const Key('heartbeat-times'),
        controller: heartbeatTimes,
        enabled: !saving,
        onChanged: _clearScheduleError,
        decoration: const InputDecoration(
          labelText: 'Horas',
          hintText: '07:00, 12:30, 17:00',
          helperText: 'Separadas por comas.',
        ),
      ),
    if (scheduleError != null) ...[
      const SizedBox(height: 10),
      Semantics(
        liveRegion: true,
        child: Text(
          scheduleError!,
          key: const Key('settings-schedule-error'),
          style: TextStyle(color: colors.error),
        ),
      ),
    ],
  ];

  void _clearScheduleError(String _) {
    if (scheduleError != null) setState(() => scheduleError = null);
  }

  List<Widget> _terminal() => [
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      value: keepTerminalOpenAfterExit,
      onChanged: (value) => setState(() => keepTerminalOpenAfterExit = value),
      title: const Text('Mantener abierta al finalizar'),
      subtitle: const Text(
        'Al terminar una sesión, incluso con Ctrl+C, la terminal queda '
        'disponible. Escribe exit para cerrarla.',
      ),
    ),
  ];

  List<Widget> _multiCli(
    bool saving,
    bool syncingMcp,
    String? statusMessage,
    ColorScheme colors,
  ) => [
    TextField(
      controller: root,
      enabled: !saving,
      decoration: const InputDecoration(
        labelText: 'Directorio de perfiles',
        hintText: '~/MultiCliProfiles',
        prefixIcon: Icon(Icons.folder_outlined, size: 18),
        helperText: 'Vacío usa MULTICLI_HOME o ~/MultiCliProfiles.',
      ),
    ),
    const SizedBox(height: 22),
    const _FieldLabel('Servidores MCP', gap: 4),
    Text(
      'Copia los MCP compartidos (.shared/mcp.json) a Claude, Codex, '
      'Antigravity y Gemini sin alterar otros ajustes.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          key: const Key('settings-sync-mcp'),
          onPressed: saving ? null : syncMcp,
          icon: syncingMcp
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync, size: 16),
          label: const Text('Sincronizar MCP'),
        ),
        if (statusMessage != null)
          Text(
            statusMessage,
            key: const Key('settings-status-message'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.primary),
          ),
      ],
    ),
  ];
}

class _TypographyPreview extends StatelessWidget {
  const _TypographyPreview({
    required this.theme,
    required this.accent,
    required this.fontScale,
    required this.fontFamily,
  });

  final String theme;
  final String accent;
  final double fontScale;
  final String fontFamily;

  @override
  Widget build(BuildContext context) {
    final brightness = switch (theme) {
      'light' => Brightness.light,
      'system' => MediaQuery.platformBrightnessOf(context),
      _ => Brightness.dark,
    };
    final previewTheme = brightness == Brightness.dark
        ? AppTheme.dark(accent, fontScale: fontScale, fontFamily: fontFamily)
        : AppTheme.light(accent, fontScale: fontScale, fontFamily: fontFamily);
    final text = previewTheme.textTheme;
    return Container(
      key: const ValueKey('settings-typography-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: previewTheme.colorScheme.surface,
        border: Border.all(color: previewTheme.colorScheme.outline),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vista previa', style: text.labelMedium),
          const SizedBox(height: 6),
          Text('Cuenta personal', style: text.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Uso disponible y próximas renovaciones.',
            key: const ValueKey('settings-preview-body'),
            style: text.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Actualizado hace un momento',
            key: const ValueKey('settings-preview-label'),
            style: text.labelSmall?.copyWith(
              color: previewTheme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text, {this.gap = 8});

  final String text;
  final double gap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: gap),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );
}

class _SectionButton extends StatelessWidget {
  const _SectionButton({
    required this.section,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final _SettingsSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: .1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(section.icon, size: 17, color: color),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      section.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: selected ? theme.colorScheme.onSurface : color,
                      ),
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

class _SliderSetting extends StatelessWidget {
  const _SliderSetting({
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.description,
    this.sliderKey,
  });

  final String title;
  final String? description;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double>? onChanged;
  final Key? sliderKey;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _FieldLabel(title, gap: 0)),
            Text(valueLabel, style: text.labelLarge),
          ],
        ),
        if (description != null) ...[
          const SizedBox(height: 2),
          Text(description!, style: text.bodySmall),
        ],
        Slider(
          key: sliderKey,
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: valueLabel,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _AccentButton extends StatelessWidget {
  const _AccentButton({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: switch (name) {
      'mint' => 'Menta',
      'amber' => 'Ámbar',
      _ => 'Cian',
    },
    child: InkResponse(
      onTap: onTap,
      radius: 22,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.onSurface
                : Colors.transparent,
            width: 2,
          ),
        ),
        child: selected
            ? const Icon(Icons.check, size: 14, color: Color(0xFF051014))
            : null,
      ),
    ),
  );
}
