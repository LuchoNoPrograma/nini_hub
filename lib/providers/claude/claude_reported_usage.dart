import 'dart:convert';
import 'dart:io';

import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:path/path.dart' as p;

/// Limits that Claude Code itself reported for a profile on a one-year token.
///
/// The status line and the heartbeat write the same file. The token is never
/// read here.
abstract final class ClaudeReportedUsage {
  static const fileName = 'status-line-usage.json';

  static bool usesLongLivedToken(Profile profile) {
    final path = p.join(profile.profileHome, '.oauth-token');
    try {
      return FileSystemEntity.typeSync(path, followLinks: false) ==
              FileSystemEntityType.file &&
          File(path).lengthSync() > 0;
    } on FileSystemException {
      return false;
    }
  }

  /// The profile's `CLAUDE_CONFIG_DIR`.
  static String configRoot(Profile profile) {
    final isolated =
        profile.kind == ProfileKind.isolated ||
        File(p.join(profile.profileHome, '.isolated')).existsSync();
    return isolated
        ? profile.profileHome
        : p.join(profile.profileHome, '.runtime');
  }

  /// Text of the final answer in `--output-format stream-json` output.
  static String? resultText(String output) {
    for (final event in _events(output)) {
      if (event['type'] == 'result') {
        final result = event['result'];
        return event['is_error'] != true && result is String ? result : null;
      }
    }
    return null;
  }

  /// Saves the last limits in stream-json [output]. Best effort: returns
  /// whether there were limits and they were saved.
  static bool saveFromStream(Profile profile, String output, DateTime now) {
    Map<String, Object>? latest;
    for (final event in _events(output)) {
      if (event['type'] != 'rate_limit_event') continue;
      final windows = _map(_map(event['rate_limit_info'])['unifiedWindows']);
      final found = <String, Object>{};
      for (final key in const ['five_hour', 'seven_day']) {
        final window = _map(windows[key]);
        final used = window['utilization'];
        final resetsAt = window['resetsAt'];
        if (used is num && resetsAt is num) {
          found[key] = {
            'used_percentage': (used * 1000).round() / 10,
            'resets_at': resetsAt,
          };
        }
      }
      if (found.isNotEmpty) latest = found;
    }
    if (latest == null) return false;
    final target = p.join(configRoot(profile), fileName);
    final temporary = File('$target.hub-$pid');
    try {
      temporary
        ..writeAsStringSync(
          jsonEncode({
            ...latest,
            'observed_at': now.millisecondsSinceEpoch ~/ 1000,
          }),
        )
        ..renameSync(target);
      return true;
    } on FileSystemException {
      // The next answer reports the limits again.
      return false;
    }
  }

  static Iterable<Map<String, dynamic>> _events(String output) sync* {
    for (final line in const LineSplitter().convert(output)) {
      if (!line.trimLeft().startsWith('{')) continue;
      try {
        yield _map(jsonDecode(line));
      } on FormatException {
        continue;
      }
    }
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};
}
