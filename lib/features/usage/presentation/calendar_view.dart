import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nini_hub/app/providers.dart';
import 'package:nini_hub/core/formatters.dart';
import 'package:nini_hub/core/widgets/app_primitives.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/profiles/presentation/profile_provider_icon.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:table_calendar/table_calendar.dart';

class UsageCalendarView extends ConsumerStatefulWidget {
  const UsageCalendarView({super.key});

  @override
  ConsumerState<UsageCalendarView> createState() => _UsageCalendarViewState();
}

class _UsageCalendarViewState extends ConsumerState<UsageCalendarView> {
  late DateTime focusedDay;

  // One pair of bounds for the month arrows and the calendar grid. The grid
  // asserts that the focused day stays inside them.
  late final DateTime _firstDay = DateTime(2023);
  late final DateTime _lastDay = () {
    final now = DateTime.now();
    return DateTime(now.year + 2, now.month, now.day);
  }();

  @override
  void initState() {
    super.initState();
    final selected = _day(ref.read(usageControllerProvider).selectedDay);
    focusedDay = selected.isBefore(_firstDay)
        ? _firstDay
        : selected.isAfter(_lastDay)
        ? _lastDay
        : selected;
  }

  bool _canShiftMonth(int offset) {
    final target = DateTime(focusedDay.year, focusedDay.month + offset);
    return !target.isBefore(DateTime(_firstDay.year, _firstDay.month)) &&
        !target.isAfter(DateTime(_lastDay.year, _lastDay.month));
  }

  void _focusMonth(DateTime day) {
    setState(() => focusedDay = _day(day));
    final selected = ref.read(usageControllerProvider).selectedDay;
    if (selected.year != day.year || selected.month != day.month) {
      ref.read(usageControllerProvider.notifier).selectDay(_day(day));
    }
  }

  void _shiftMonth(int offset) {
    if (!_canShiftMonth(offset)) return;
    _focusMonth(DateTime(focusedDay.year, focusedDay.month + offset, 1));
  }

  void _selectDay(DateTime day) {
    final selected = _day(day);
    _focusMonth(selected);
    ref.read(usageControllerProvider.notifier).selectDay(selected);
  }

  void _goToday() {
    final today = _day(DateTime.now());
    _focusMonth(today);
    ref.read(usageControllerProvider.notifier).selectDay(today);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(usageControllerProvider);
    final controller = ref.read(usageControllerProvider.notifier);
    if (!state.isCalendarInitialized) {
      final failure = state.calendarFailure;
      if (failure != null) {
        return EmptyState(
          icon: Icons.error_outline,
          title: 'No se pudo cargar el calendario',
          message: failure.message,
          action: FilledButton.icon(
            onPressed: state.isCalendarLoading ? null : controller.loadCalendar,
            icon: const Icon(Icons.refresh),
            label: const Text('Reintentar'),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final calendar = state.calendar.days;
    final selected = _day(state.selectedDay);
    final monthData = calendar.entries
        .where(
          (entry) =>
              entry.key.year == focusedDay.year &&
              entry.key.month == focusedDay.month,
        )
        .map((entry) => entry.value)
        .toList();
    return SingleChildScrollView(
      // The section is rebuilt on every tab switch; the storage key brings the
      // scroll position back.
      key: const PageStorageKey<String>('usage-calendar-scroll'),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatisticsHeader(
            focusedDay: focusedDay,
            onToday: _goToday,
            onPrevious: _canShiftMonth(-1) ? () => _shiftMonth(-1) : null,
            onNext: _canShiftMonth(1) ? () => _shiftMonth(1) : null,
          ),
          const SizedBox(height: 8),
          // Fixed height: the page must not shift on every background sync.
          SizedBox(
            height: 2,
            child: state.isCalendarLoading
                ? const RepaintBoundary(
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      backgroundColor: Colors.transparent,
                    ),
                  )
                : null,
          ),
          if (state.calendarFailure != null)
            _UsageCalendarFailureBanner(
              message: state.calendarFailure!.message,
              busy: state.isCalendarLoading,
              onRetry: controller.loadCalendar,
              onDismiss: controller.clearCalendarFailure,
            ),
          const SizedBox(height: 10),
          _MonthSummary(days: monthData),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final trend = _UsageTrend(
                data: calendar,
                anchorDay: selected,
                onDaySelected: _selectDay,
              );
              final monthGrid = _CalendarPanel(
                data: calendar,
                focusedDay: focusedDay,
                firstDay: _firstDay,
                lastDay: _lastDay,
                selectedDay: selected,
                onSelected: _selectDay,
                onPageChanged: _focusMonth,
              );
              final inspector = _DayInspector(
                day: selected,
                data: state.calendar[selected],
              );
              if (constraints.maxWidth >= 840) {
                // The detail sits beside both the trend and the calendar, so
                // picking a day in either one never needs a scroll.
                return SizedBox(
                  height: _trendHeight + 12 + _calendarHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          children: [
                            SizedBox(height: _trendHeight, child: trend),
                            const SizedBox(height: 12),
                            Expanded(child: monthGrid),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(flex: 2, child: inspector),
                    ],
                  ),
                );
              }
              return Column(
                children: [
                  SizedBox(height: _trendHeight, child: trend),
                  const SizedBox(height: 12),
                  SizedBox(height: _calendarHeight, child: monthGrid),
                  const SizedBox(height: 12),
                  SizedBox(height: 440, child: inspector),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

const double _trendHeight = 268;
const double _calendarHeight = 392;

class _StatisticsHeader extends StatelessWidget {
  const _StatisticsHeader({
    required this.focusedDay,
    required this.onToday,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime focusedDay;
  final VoidCallback onToday;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            'Estadísticas de uso',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineMedium,
          ),
        ),
        TextButton(onPressed: onToday, child: const Text('Hoy')),
        const SizedBox(width: 6),
        Container(
          height: 40,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: theme.colorScheme.outline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIconButton(
                icon: Icons.chevron_left,
                tooltip: 'Mes anterior',
                onPressed: onPrevious,
              ),
              // Fixed width: the arrows stay under the pointer while paging.
              SizedBox(
                width: 132,
                child: Text(
                  formatMonth(focusedDay),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              AppIconButton(
                icon: Icons.chevron_right,
                tooltip: 'Mes siguiente',
                onPressed: onNext,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MonthSummary extends StatelessWidget {
  const _MonthSummary({required this.days});

  final List<UsageCalendarDay> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var tokens = 0;
    var activeDays = 0;
    var checks = 0;
    var failed = 0;
    UsageCalendarDay? peak;
    for (final day in days) {
      tokens += day.tokens;
      if (day.tokens > 0) activeDays++;
      checks += day.successfulChecks + day.failedChecks;
      failed += day.failedChecks;
      if (day.tokens > (peak?.tokens ?? 0)) peak = day;
    }
    final items = [
      _SummaryItem(
        label: 'Tokens del mes',
        value: formatCompactInt(tokens),
        caption: activeDays == 1
            ? '1 día con consumo'
            : '$activeDays días con consumo',
        tooltip: formatTokenDetails(tokens),
        highlighted: true,
      ),
      _SummaryItem(
        label: 'Promedio diario',
        value: activeDays == 0 ? '—' : formatCompactInt(tokens ~/ activeDays),
        caption: 'en días con consumo',
      ),
      _SummaryItem(
        label: 'Día de mayor uso',
        value: peak == null ? '—' : formatCompactInt(peak.tokens),
        caption: peak == null
            ? 'sin consumo'
            : '${peak.day.day} ${_shortMonth(peak.day)}',
      ),
      _SummaryItem(
        label: 'Comprobaciones',
        value: formatInteger(checks),
        caption: failed == 0
            ? 'sin fallos'
            : '${formatInteger(failed)} ${failed == 1 ? 'fallida' : 'fallidas'}',
        tooltip: 'Consultas automáticas o manuales al estado de las cuentas',
        alert: failed > 0,
      ),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outline),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            for (var index = 0; index < items.length; index++) ...[
              if (index > 0)
                VerticalDivider(
                  width: 1,
                  color: theme.colorScheme.outlineVariant,
                ),
              Expanded(child: items[index]),
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({
    required this.label,
    required this.value,
    required this.caption,
    this.tooltip,
    this.highlighted = false,
    this.alert = false,
  });

  final String label;
  final String value;
  final String caption;
  final String? tooltip;
  final bool highlighted;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineLarge?.copyWith(
              color: highlighted ? theme.colorScheme.primary : null,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: alert
                ? muted?.copyWith(color: theme.colorScheme.error)
                : muted,
          ),
        ],
      ),
    );
    return tooltip == null
        ? content
        : Tooltip(message: tooltip!, child: content);
  }
}

class _UsageCalendarFailureBanner extends StatelessWidget {
  const _UsageCalendarFailureBanner({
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
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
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

class _CalendarPanel extends StatelessWidget {
  const _CalendarPanel({
    required this.data,
    required this.focusedDay,
    required this.firstDay,
    required this.lastDay,
    required this.selectedDay,
    required this.onSelected,
    required this.onPageChanged,
  });

  final Map<DateTime, UsageCalendarDay> data;
  final DateTime focusedDay;
  final DateTime firstDay;
  final DateTime lastDay;
  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelected;
  final ValueChanged<DateTime> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var busiest = 0;
    for (final entry in data.entries) {
      if (entry.key.year == focusedDay.year &&
          entry.key.month == focusedDay.month &&
          entry.value.tokens > busiest) {
        busiest = entry.value.tokens;
      }
    }
    _CalendarCell cell(
      DateTime day, {
      bool today = false,
      bool selected = false,
    }) {
      final value = data[_day(day)];
      return _CalendarCell(
        day: day,
        data: value,
        level: _heatLevel(value?.tokens ?? 0, busiest),
        today: today,
        selected: selected,
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outline),
      ),
      child: Column(
        children: [
          TableCalendar<UsageCalendarDay>(
            locale: 'es',
            firstDay: firstDay,
            lastDay: lastDay,
            focusedDay: focusedDay,
            selectedDayPredicate: (day) => isSameDay(day, selectedDay),
            onDaySelected: (selected, _) => onSelected(selected),
            onPageChanged: onPageChanged,
            startingDayOfWeek: StartingDayOfWeek.monday,
            rowHeight: 53,
            daysOfWeekHeight: 24,
            sixWeekMonthsEnforced: true,
            headerVisible: false,
            availableGestures: AvailableGestures.horizontalSwipe,
            daysOfWeekStyle: DaysOfWeekStyle(
              weekdayStyle: theme.textTheme.labelSmall!.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              weekendStyle: theme.textTheme.labelSmall!.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            calendarStyle: CalendarStyle(
              outsideDaysVisible: true,
              cellMargin: const EdgeInsets.all(2),
            ),
            calendarBuilders: CalendarBuilders(
              defaultBuilder: (context, day, _) => cell(day),
              todayBuilder: (context, day, _) => cell(day, today: true),
              outsideBuilder: (context, day, _) =>
                  Opacity(opacity: .38, child: cell(day)),
              selectedBuilder: (context, day, _) => cell(
                day,
                today: isSameDay(day, DateTime.now()),
                selected: true,
              ),
            ),
          ),
          const Spacer(),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const _HeatLegend(),
              _CalendarLegend(
                marker: StatusDot(color: theme.colorScheme.error, size: 6),
                label: 'Comprobación fallida',
              ),
              _CalendarLegend(
                marker: Icon(
                  Icons.autorenew,
                  size: 12,
                  color: theme.colorScheme.tertiary,
                ),
                label: 'Renovación',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Steps of the token heat scale; zero means no recorded consumption.
const int _heatSteps = 4;

int _heatLevel(int tokens, int busiest) {
  if (tokens <= 0 || busiest <= 0) return 0;
  return (tokens / busiest * _heatSteps).ceil().clamp(1, _heatSteps);
}

Color _heatColor(ColorScheme colors, int level) => level == 0
    ? colors.surfaceContainer.withValues(alpha: .55)
    : Color.alphaBlend(
        colors.primary.withValues(alpha: .02 + level * .1),
        colors.surfaceContainerLow,
      );

class _HeatLegend extends StatelessWidget {
  const _HeatLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Tooltip(
      message: 'Tokens de cada día frente al día de mayor uso del mes',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Menos', style: style),
          const SizedBox(width: 5),
          for (var level = 0; level <= _heatSteps; level++)
            Container(
              width: 12,
              height: 12,
              margin: const EdgeInsets.only(right: 3),
              decoration: BoxDecoration(
                color: _heatColor(theme.colorScheme, level),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          const SizedBox(width: 2),
          Text('Más tokens', style: style),
        ],
      ),
    );
  }
}

class _CalendarCell extends StatelessWidget {
  const _CalendarCell({
    required this.day,
    required this.data,
    required this.level,
    this.today = false,
    this.selected = false,
  });

  final DateTime day;
  final UsageCalendarDay? data;
  final int level;
  final bool today;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final alert = (data?.failedChecks ?? 0) > 0;
    final tokens = data?.tokens ?? 0;
    final renewal = (data?.renewalCount ?? 0) > 0;
    final tooltip = <String>[
      formatFullDate(day),
      if (today) 'Hoy',
      if (tokens > 0) formatTokenDetails(tokens),
      if ((data?.resetCount ?? 0) > 0) 'Reinicio previsto',
      if ((data?.renewalCount ?? 0) > 0) 'Renovación',
      if (alert) 'Comprobación fallida',
      if (data == null) 'Sin registros',
      if ((data?.successfulChecks ?? 0) > 0)
        '${data!.successfulChecks} comprobaciones con datos',
    ].join('\n');
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 300),
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip.replaceAll('\n', ', '),
        child: AnimatedContainer(
          key: ValueKey('calendar-day-${day.year}-${day.month}-${day.day}'),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
          decoration: BoxDecoration(
            color: _heatColor(theme.colorScheme, level),
            borderRadius: BorderRadius.circular(5),
            // Always present so selecting a day does not move its content.
            border: Border.all(
              width: 1.5,
              color: selected
                  ? theme.colorScheme.primary
                  : today
                  ? theme.colorScheme.onSurfaceVariant
                  : Colors.transparent,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '${day.day}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected ? theme.colorScheme.primary : null,
                      fontWeight: selected || today
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  const Spacer(),
                  if (renewal)
                    Icon(
                      Icons.autorenew,
                      size: 12,
                      color: theme.colorScheme.tertiary,
                    ),
                  if (alert) ...[
                    const SizedBox(width: 4),
                    StatusDot(color: theme.colorScheme.error, size: 6),
                  ],
                ],
              ),
              const Spacer(),
              if (tokens > 0)
                Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatCompactInt(tokens),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend({required this.marker, required this.label});

  final Widget marker;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        marker,
        const SizedBox(width: 5),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _DayInspector extends StatefulWidget {
  const _DayInspector({required this.day, required this.data});

  final DateTime day;
  final UsageCalendarDay? data;

  @override
  State<_DayInspector> createState() => _DayInspectorState();
}

class _DayInspectorState extends State<_DayInspector> {
  // Null follows the default: idle accounts open only when nothing else does.
  bool? _showIdle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = widget.data;
    final accounts = data?.accounts ?? const <UsageAccountDay>[];
    final active = [
      for (final account in accounts)
        if (account.tokens > 0) account,
    ];
    final idle = [
      for (final account in accounts)
        if (account.tokens <= 0) account,
    ];
    final showIdle = _showIdle ?? active.isEmpty;
    final rows = [...active, if (showIdle) ...idle];
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Detalle de ${formatFullDate(widget.day)}',
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: theme.colorScheme.outline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DayHeader(day: widget.day, data: data),
            Divider(height: 1, color: theme.colorScheme.outlineVariant),
            Expanded(
              child: accounts.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 28,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'No hay datos para este día',
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: rows.length + (idle.isEmpty ? 0 : 1),
                      itemBuilder: (context, index) {
                        if (idle.isNotEmpty && index == active.length) {
                          return _IdleAccountsToggle(
                            accounts: idle,
                            expanded: showIdle,
                            onPressed: () =>
                                setState(() => _showIdle = !showIdle),
                          );
                        }
                        final account =
                            rows[index > active.length ? index - 1 : index];
                        return _AccountDayRow(
                          key: ValueKey<String>(account.profileId),
                          account: account,
                          busiest: active.isEmpty ? 0 : active.first.tokens,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.data});

  final DateTime day;
  final UsageCalendarDay? data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = data?.tokens ?? 0;
    final accounts = data?.accounts.length ?? 0;
    final failed = data?.failedChecks ?? 0;
    final checks = (data?.successfulChecks ?? 0) + failed;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatFullDate(day),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  accounts == 0
                      ? 'Sin actividad registrada'
                      : '$accounts ${accounts == 1 ? 'cuenta con registros' : 'cuentas con registros'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
                if (checks > 0) ...[
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      text: checks == 1
                          ? '1 comprobación'
                          : '${formatInteger(checks)} comprobaciones',
                      children: [
                        if (failed > 0)
                          TextSpan(
                            text:
                                ' · ${formatInteger(failed)} ${failed == 1 ? 'fallida' : 'fallidas'}',
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                      ],
                    ),
                    style: muted,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: formatTokenDetails(tokens),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatCompactInt(tokens),
                  style: theme.textTheme.headlineLarge?.copyWith(
                    color: tokens > 0 ? theme.colorScheme.primary : null,
                  ),
                ),
                Text('tokens', style: muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IdleAccountsToggle extends StatelessWidget {
  const _IdleAccountsToggle({
    required this.accounts,
    required this.expanded,
    required this.onPressed,
  });

  final List<UsageAccountDay> accounts;
  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failing = accounts.where((item) => item.failedChecks > 0).length;
    return Semantics(
      button: true,
      expanded: expanded,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 22,
                child: Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 17,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  '${accounts.length} sin tokens registrados',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (failing > 0)
                Text(
                  '$failing con fallos',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountDayRow extends StatelessWidget {
  const _AccountDayRow({
    super.key,
    required this.account,
    required this.busiest,
  });

  final UsageAccountDay account;

  /// Tokens of the account with the most consumption that day; the bars of
  /// every row share this scale.
  final int busiest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final checks = account.successfulChecks + account.failedChecks;
    final remaining = account.lowestRemaining?.clamp(0, 100).toDouble();
    final provider = profileProviderOrNull(account.toolKey);
    final details = <String>[
      '${account.displayName}${provider == null ? '' : ' · ${provider.productName}'}',
      if (account.email.isNotEmpty) account.email,
      if (account.tokens > 0) '${formatInteger(account.tokens)} tokens',
      if (checks > 0)
        '$checks ${checks == 1 ? 'comprobación' : 'comprobaciones'}',
      if (account.resetCount > 0)
        '${account.resetCount} ${account.resetCount == 1 ? 'reinicio previsto' : 'reinicios previstos'}',
      if (account.renewalCount > 0)
        '${account.renewalCount} ${account.renewalCount == 1 ? 'renovación' : 'renovaciones'}',
      if (remaining != null)
        'La cuota más baja del día llegó a ${remaining.toStringAsFixed(0)}% disponible',
    ];
    return Tooltip(
      message: details.join('\n'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          children: [
            if (provider == null)
              Icon(
                Icons.person_outline,
                size: 22,
                color: colors.onSurfaceVariant,
              )
            else
              ProfileProviderIcon(toolKey: account.toolKey, size: 22),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          account.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      if (account.email.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          flex: 2,
                          child: Text(
                            account.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (account.tokens > 0) ...[
                    const SizedBox(height: 5),
                    LinearProgressIndicator(
                      key: ValueKey('calendar-tokens-${account.profileId}'),
                      value: busiest <= 0
                          ? 0
                          : (account.tokens / busiest).clamp(0, 1).toDouble(),
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(2),
                      color: colors.primary,
                      backgroundColor: colors.surfaceContainerHighest,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 14),
            // Minimum width: the bars of every row end at the same point.
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 84),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (account.tokens > 0)
                    Text(
                      formatCompactInt(account.tokens),
                      style: theme.textTheme.titleMedium,
                    ),
                  if (account.failedChecks > 0)
                    Text(
                      '${account.failedChecks} ${account.failedChecks == 1 ? 'fallida' : 'fallidas'}',
                      style: muted?.copyWith(color: colors.error),
                    )
                  else if (remaining != null)
                    Text(
                      'mín. ${remaining.toStringAsFixed(0)}% libre',
                      style: muted?.copyWith(
                        color: remaining <= 10
                            ? colors.error
                            : remaining <= 25
                            ? colors.tertiary
                            : null,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UsageTrend extends StatefulWidget {
  const _UsageTrend({
    required this.data,
    required this.anchorDay,
    required this.onDaySelected,
  });

  final Map<DateTime, UsageCalendarDay> data;
  final DateTime anchorDay;
  final ValueChanged<DateTime> onDaySelected;

  @override
  State<_UsageTrend> createState() => _UsageTrendState();
}

class _UsageTrendState extends State<_UsageTrend> {
  int range = 14;

  // Hover lives outside setState: moving the pointer only rebuilds the summary
  // line, never the chart.
  final ValueNotifier<int?> _focusedIndex = ValueNotifier<int?>(null);

  // fl_chart restarts its implicit animation whenever it receives a
  // LineChartData that is not equal to the previous one, and callbacks created
  // during build are never equal. The data is therefore rebuilt only when one
  // of its inputs changes.
  LineChartData? _chartData;
  // Theme.of returns a new ThemeData instance per call, so the cache compares
  // the two theme values the chart actually draws with.
  ColorScheme? _chartColors;
  TextStyle? _chartLabelStyle;
  DateTime? _chartAnchor;
  DateTime? _chartToday;
  int? _chartRange;
  List<int> _chartValues = const [];
  Duration _chartDuration = Duration.zero;

  @override
  void didUpdateWidget(covariant _UsageTrend oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameDay(oldWidget.anchorDay, widget.anchorDay)) {
      _focusedIndex.value = null;
    }
  }

  @override
  void dispose() {
    _focusedIndex.dispose();
    super.dispose();
  }

  LineChartData _resolveChartData({
    required ThemeData theme,
    required DateTime anchor,
    required DateTime today,
    required List<DateTime> days,
    required List<int> values,
    required _ChartScale scale,
  }) {
    final cached = _chartData;
    final sameWindow = _chartAnchor == anchor && _chartRange == range;
    if (cached != null &&
        sameWindow &&
        _chartToday == today &&
        _chartColors == theme.colorScheme &&
        _chartLabelStyle == theme.textTheme.labelSmall &&
        listEquals(_chartValues, values)) {
      return cached;
    }
    // New values in the same window ease in. A different window shows other
    // dates at the same positions, so interpolating between them means nothing.
    _chartDuration = cached != null && sameWindow
        ? const Duration(milliseconds: 180)
        : Duration.zero;
    _chartColors = theme.colorScheme;
    _chartLabelStyle = theme.textTheme.labelSmall;
    _chartAnchor = anchor;
    _chartToday = today;
    _chartRange = range;
    _chartValues = values;
    return _chartData = _buildChartData(
      theme: theme,
      today: today,
      days: days,
      values: values,
      scale: scale,
    );
  }

  LineChartData _buildChartData({
    required ThemeData theme,
    required DateTime today,
    required List<DateTime> days,
    required List<int> values,
    required _ChartScale scale,
  }) {
    final todayIndex = days.indexWhere((day) => isSameDay(day, today));
    final spots = [
      for (var index = 0; index < values.length; index++)
        FlSpot(index.toDouble(), values[index].toDouble()),
    ];
    return LineChartData(
      minX: 0,
      maxX: (days.length - 1).toDouble(),
      minY: 0,
      maxY: scale.maximum,
      extraLinesData: ExtraLinesData(
        verticalLines: [
          if (todayIndex >= 0)
            VerticalLine(
              x: todayIndex.toDouble(),
              color: theme.colorScheme.tertiary.withValues(alpha: .7),
              strokeWidth: 1,
              dashArray: [4, 4],
              label: VerticalLineLabel(
                show: true,
                alignment: Alignment.topLeft,
                padding: const EdgeInsets.only(left: 4, bottom: 3),
                style: theme.textTheme.labelSmall!.copyWith(
                  color: theme.colorScheme.tertiary,
                  fontWeight: FontWeight.w700,
                ),
                labelResolver: (_) => 'HOY',
              ),
            ),
        ],
      ),
      borderData: FlBorderData(show: false),
      gridData: FlGridData(
        drawVerticalLine: false,
        horizontalInterval: scale.interval,
        getDrawingHorizontalLine: (_) =>
            FlLine(color: theme.colorScheme.outlineVariant, strokeWidth: 1),
      ),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(
          sideTitles: SideTitles(showTitles: false),
        ),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 46,
            interval: scale.interval,
            getTitlesWidget: (value, meta) => SideTitleWidget(
              meta: meta,
              child: Text(
                formatCompactInt(value.round()),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            interval: 1,
            reservedSize: 34,
            getTitlesWidget: (value, meta) {
              // Counted back from the last day, which always has a label;
              // the axis default printed it on top of its neighbour.
              final step = days.length <= 7
                  ? 1
                  : days.length <= 14
                  ? 3
                  : days.length <= 30
                  ? 7
                  : 15;
              if ((days.length - 1 - value.round()) % step != 0) {
                return const SizedBox.shrink();
              }
              final day = days[value.round().clamp(0, days.length - 1)];
              final isToday = isSameDay(day, today);
              final label = '${day.day} ${_shortMonth(day)}';
              return SideTitleWidget(
                meta: meta,
                space: 7,
                child: Text(
                  isToday ? 'Hoy\n$label' : label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isToday
                        ? theme.colorScheme.tertiary
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: isToday ? FontWeight.w700 : null,
                  ),
                ),
              );
            },
          ),
        ),
      ),
      lineTouchData: LineTouchData(
        enabled: true,
        touchSpotThreshold: 24,
        mouseCursorResolver: (_, response) =>
            response?.lineBarSpots?.isNotEmpty == true
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        touchCallback: (event, response) {
          final spot = response?.lineBarSpots?.firstOrNull;
          final nextIndex = event.isInterestedForInteractions
              ? spot?.x.round()
              : null;
          _focusedIndex.value = nextIndex;
          if (event is FlTapUpEvent && nextIndex != null) {
            widget.onDaySelected(days[nextIndex.clamp(0, days.length - 1)]);
          }
        },
        getTouchedSpotIndicator: (barData, indexes) => indexes
            .map(
              (_) => TouchedSpotIndicatorData(
                FlLine(
                  color: theme.colorScheme.primary.withValues(alpha: .35),
                  strokeWidth: 1,
                  dashArray: [3, 3],
                ),
                FlDotData(
                  getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                    radius: 4,
                    color: theme.colorScheme.primary,
                    strokeWidth: 2,
                    strokeColor: theme.colorScheme.surface,
                  ),
                ),
              ),
            )
            .toList(),
        touchTooltipData: LineTouchTooltipData(
          maxContentWidth: 170,
          fitInsideHorizontally: true,
          fitInsideVertically: true,
          getTooltipColor: (_) => theme.colorScheme.inverseSurface,
          getTooltipItems: (touchedSpots) => touchedSpots.map((spot) {
            final index = spot.x.round().clamp(0, days.length - 1);
            return LineTooltipItem(
              '${formatFullDate(days[index])}\n'
              '${formatTokenDetails(values[index])}',
              theme.textTheme.labelSmall!.copyWith(
                color: theme.colorScheme.onInverseSurface,
                fontWeight: FontWeight.w600,
              ),
            );
          }).toList(),
        ),
      ),
      lineBarsData: [
        LineChartBarData(
          spots: spots,
          isCurved: true,
          preventCurveOverShooting: true,
          curveSmoothness: .2,
          barWidth: 2.2,
          color: theme.colorScheme.primary,
          dotData: FlDotData(
            show: true,
            checkToShowDot: (spot, _) => spot.y > 0 && days.length <= 30,
            getDotPainter: (_, _, _, _) => FlDotCirclePainter(
              radius: 2.6,
              color: theme.colorScheme.surface,
              strokeWidth: 1.8,
              strokeColor: theme.colorScheme.primary,
            ),
          ),
          belowBarData: BarAreaData(
            show: true,
            color: theme.colorScheme.primary.withValues(alpha: .07),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final anchor = _day(widget.anchorDay);
    final today = _day(DateTime.now());
    // Calendar arithmetic, not a 24-hour subtraction: across a daylight-saving
    // change the latter lands on 23:00 or 01:00 and misses the midnight keys.
    final days = List.generate(
      range,
      (index) =>
          DateTime(anchor.year, anchor.month, anchor.day - (range - 1 - index)),
    );
    final values = [for (final day in days) widget.data[day]?.tokens ?? 0];
    final maximum = values.fold<int>(
      0,
      (current, value) => value > current ? value : current,
    );
    final total = values.fold<int>(0, (sum, value) => sum + value);
    final activeDays = values.where((value) => value > 0).length;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 11, 14, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Evolución de tokens',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${formatDate(days.first)} – ${formatDate(days.last)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 7, label: Text('7 d')),
                  ButtonSegment(value: 14, label: Text('14 d')),
                  ButtonSegment(value: 30, label: Text('30 d')),
                  ButtonSegment(value: 90, label: Text('90 d')),
                ],
                selected: {range},
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  side: BorderSide(color: theme.colorScheme.outline),
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  selectedForegroundColor: theme.colorScheme.primary,
                  selectedBackgroundColor: theme.colorScheme.primary.withValues(
                    alpha: .14,
                  ),
                ),
                onSelectionChanged: (selection) {
                  _focusedIndex.value = null;
                  setState(() => range = selection.first);
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<int?>(
            valueListenable: _focusedIndex,
            builder: (context, focused, _) {
              final selectedIndex = focused?.clamp(0, days.length - 1);
              final selectedDay = selectedIndex == null
                  ? null
                  : days[selectedIndex];
              final selectedData = selectedDay == null
                  ? null
                  : widget.data[selectedDay];
              return AnimatedSize(
                duration: const Duration(milliseconds: 160),
                alignment: Alignment.centerLeft,
                child: selectedDay == null
                    ? Text(
                        '${formatCompactInt(total)} tokens registrados · ${formatCompactInt(total ~/ range)} por día · $activeDays días con tokens',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    : Row(
                        children: [
                          Text(
                            formatDate(selectedDay),
                            style: theme.textTheme.labelLarge,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '${formatCompactInt(selectedData?.tokens ?? 0)} tokens',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '${selectedData?.accounts.length ?? 0} ${selectedData?.accounts.length == 1 ? 'cuenta' : 'cuentas'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
              );
            },
          ),
          const SizedBox(height: 8),
          Expanded(
            child: maximum == 0
                ? Center(
                    child: Text(
                      'No hay tokens registrados en este período',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                // The chart repaints on hover and while it animates; the
                // boundary keeps that from repainting the rest of the page.
                : RepaintBoundary(
                    child: Padding(
                      // Room for the half of the last date past the axis.
                      padding: const EdgeInsets.only(right: 20),
                      child: LineChart(
                        _resolveChartData(
                          theme: theme,
                          anchor: anchor,
                          today: today,
                          days: days,
                          values: values,
                          scale: _ChartScale.fromMaximum(maximum),
                        ),
                        duration: _chartDuration,
                        curve: Curves.easeOutCubic,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ChartScale {
  const _ChartScale({required this.maximum, required this.interval});

  factory _ChartScale.fromMaximum(int maximum) {
    if (maximum <= 0) return const _ChartScale(maximum: 1, interval: 1);
    final rawInterval = maximum / 4;
    final magnitude = rawInterval < 1
        ? 1.0
        : math.pow(10, math.log(rawInterval) ~/ math.ln10).toDouble();
    final normalized = rawInterval / magnitude;
    final nice = normalized <= 1
        ? 1.0
        : normalized <= 2
        ? 2.0
        : normalized <= 2.5
        ? 2.5
        : normalized <= 5
        ? 5.0
        : 10.0;
    final interval = nice * magnitude;
    var axisMaximum = (maximum / interval).ceil() * interval;
    if (axisMaximum <= maximum) axisMaximum += interval;
    return _ChartScale(maximum: axisMaximum, interval: interval);
  }

  final double maximum;
  final double interval;
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

String _shortMonth(DateTime value) => const [
  'ene',
  'feb',
  'mar',
  'abr',
  'may',
  'jun',
  'jul',
  'ago',
  'sep',
  'oct',
  'nov',
  'dic',
][value.month - 1];
