import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/providers/claude/claude_reported_usage.dart';
import 'package:path/path.dart' as p;

final class ClaudeHttpResponse {
  const ClaudeHttpResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

/// Result of asking Claude Code to check and renew a profile's session.
final class ClaudeSessionRenewalResult {
  const ClaudeSessionRenewalResult({this.loggedIn, this.diagnostic});

  /// Whether Claude Code still reports a login, or null when the check could
  /// not determine it.
  final bool? loggedIn;

  /// Short sanitized diagnostic when the renewal check failed or did not run.
  final String? diagnostic;
}

/// Lets Claude Code check its own session, which renews an expired access
/// token.
typedef ClaudeSessionRenewal =
    Future<ClaudeSessionRenewalResult> Function(Profile profile);

/// Asks Claude Code for one minimal answer, which reports and saves the current
/// limits of a profile on a one-year token. It spends a little quota.
///
/// Returns null when the limits were saved, or a short sanitized reason.
typedef ClaudeLimitsRequest = Future<String?> Function(Profile profile);

typedef ClaudeHttpGet =
    Future<ClaudeHttpResponse> Function(
      Uri uri,
      Map<String, String> headers,
      Duration timeout,
    );

/// Reads the subscription quota that Claude Code's `/usage` shows.
///
/// The token is read from the profile's own credential file and is never
/// refreshed here: Claude Code owns rotation. When the access token expired,
/// [renewSession] asks Claude Code itself to renew it, under its own lock, so
/// a session running with that profile keeps working.
class ClaudeUsageClient {
  const ClaudeUsageClient({
    this.baseUrl = 'https://api.anthropic.com',
    this.timeout = const Duration(seconds: 15),
    this.httpGet,
    this.renewSession,
    this.requestLimits,
    this.now,
  });

  final String baseUrl;
  final Duration timeout;
  final ClaudeHttpGet? httpGet;
  final ClaudeSessionRenewal? renewSession;

  /// Only set for reads the user asked for; without it a one-year token shows
  /// the last reported limits and spends nothing.
  final ClaudeLimitsRequest? requestLimits;
  final DateTime Function()? now;

  static const primaryMinutes = 300;
  static const weeklyMinutes = 10080;

  Future<UsageSnapshot> refresh(Profile profile) async {
    final started = _now();
    UsageSnapshot failure(
      UsageRefreshStatus status,
      String code,
      String message,
    ) => UsageSnapshot(
      status: status,
      startedAt: started,
      completedAt: _now(),
      errorCode: code,
      errorMessage: message,
    );

    if (!Directory(profile.profileHome).existsSync()) {
      return failure(
        UsageRefreshStatus.profileMissing,
        'PROFILE_MISSING',
        'La carpeta del perfil no existe.',
      );
    }
    UsageSnapshot unlinked() => failure(
      UsageRefreshStatus.authRequired,
      'AUTH_REQUIRED',
      'Vincula la cuenta de Claude para consultar su uso.',
    );
    UsageSnapshot sessionEnded() => failure(
      UsageRefreshStatus.authRequired,
      'TOKEN_EXPIRED',
      'La sesión de Claude terminó y no se puede renovar. Vuelve a vincular la cuenta.',
    );

    // A one-year token cannot read `/api/oauth/usage`, and the stored login is
    // not the credential in use: show what Claude Code itself last reported.
    if (ClaudeReportedUsage.usesLongLivedToken(profile)) {
      final requestFailure = await requestLimits?.call(profile);
      return _reportedUsage(profile, started, requestFailure);
    }

    var credentials = _readCredentials(profile);
    if (credentials == null) return unlinked();
    if (credentials.accessExpired(_now())) {
      if (!credentials.renewable(_now())) return sessionEnded();
      final renew = renewSession;
      String? renewalDiagnostic;
      if (renew != null) {
        final renewal = await renew(profile);
        if (renewal.loggedIn == false) return sessionEnded();
        renewalDiagnostic = renewal.diagnostic?.trim();
        credentials = _readCredentials(profile);
        if (credentials == null) return unlinked();
        if (credentials.accessExpired(_now()) &&
            !credentials.renewable(_now())) {
          return sessionEnded();
        }
      }
      if (credentials.accessExpired(_now())) {
        // The session is still valid but Claude Code did not renew it yet;
        // the automatic refresh tries again later.
        const baseMessage =
            'Claude Code aún no renovó el acceso de este perfil; se reintentará.';
        return failure(
          UsageRefreshStatus.unavailable,
          'TOKEN_REFRESHABLE',
          renewalDiagnostic == null || renewalDiagnostic.isEmpty
              ? baseMessage
              : '$baseMessage ($renewalDiagnostic)',
        );
      }
    }

    final headers = {
      'Authorization': 'Bearer ${credentials.accessToken}',
      'anthropic-beta': 'oauth-2025-04-20',
      'Accept': 'application/json',
    };
    try {
      final responses = await Future.wait([
        _get('/api/oauth/usage', headers),
        _get('/api/oauth/profile', headers),
      ]);
      final usage = responses[0];
      if (usage.statusCode == 401 || usage.statusCode == 403) {
        return failure(
          UsageRefreshStatus.authRequired,
          'TOKEN_INVALIDATED',
          'Claude rechazó la credencial del perfil. Vuelve a vincular la cuenta.',
        );
      }
      if (usage.statusCode == 429) {
        return failure(
          UsageRefreshStatus.unavailable,
          'RATE_LIMITED',
          'Claude limitó las consultas de uso. Intenta de nuevo en unos minutos.',
        );
      }
      if (usage.statusCode != 200) {
        return failure(
          UsageRefreshStatus.error,
          'HTTP_${usage.statusCode}',
          'Claude respondió ${usage.statusCode} al consultar el uso.',
        );
      }
      final windows = parseWindows(_decode(usage.body));
      final profileJson = responses[1].statusCode == 200
          ? _decode(responses[1].body)
          : const <String, dynamic>{};
      final account = _map(profileJson['account']);
      return UsageSnapshot(
        status: windows.isEmpty
            ? UsageRefreshStatus.partial
            : UsageRefreshStatus.success,
        startedAt: started,
        completedAt: _now(),
        planType:
            credentials.subscriptionType ??
            _planFromOrganization(_map(profileJson['organization'])),
        accountEmail: account['email'] as String?,
        accountDisplayName: account['display_name'] as String?,
        errorCode: windows.isEmpty ? 'PARTIAL_METADATA' : null,
        errorMessage: windows.isEmpty
            ? 'Claude no devolvió ventanas de uso.'
            : null,
        rateLimitsReadSucceeded: windows.isNotEmpty,
        windows: windows,
      );
    } on TimeoutException {
      return failure(
        UsageRefreshStatus.timeout,
        'TIMEOUT',
        'Claude no respondió a tiempo.',
      );
    } on SocketException catch (error) {
      return failure(
        UsageRefreshStatus.error,
        'NETWORK_ERROR',
        'Sin conexión con Claude: ${error.message}',
      );
    } on HttpException catch (error) {
      return failure(
        UsageRefreshStatus.error,
        'NETWORK_ERROR',
        'Sin conexión con Claude: ${error.message}',
      );
    } on FormatException {
      return failure(
        UsageRefreshStatus.error,
        'PROTOCOL_ERROR',
        'Claude devolvió una respuesta de uso que no se pudo leer.',
      );
    }
  }

  /// Reads the limits that the Claude Code status line saved for [profile].
  /// It never contacts Claude and never reads the token. [requestFailure] says
  /// why a requested update did not bring newer limits.
  UsageSnapshot _reportedUsage(
    Profile profile,
    DateTime started,
    String? requestFailure,
  ) {
    final root = ClaudeReportedUsage.configRoot(profile);
    Map<String, dynamic> read(String name) {
      try {
        return _decode(File(p.join(root, name)).readAsStringSync());
      } on FormatException {
        return const {};
      } on FileSystemException {
        return const {};
      }
    }

    DateTime? instant(Object? seconds) => seconds is num && seconds > 0
        ? DateTime.fromMillisecondsSinceEpoch(
            (seconds * 1000).round(),
            isUtc: true,
          )
        : null;

    final reported = read(ClaudeReportedUsage.fileName);
    final observedAt = instant(reported['observed_at']);
    var restarted = false;
    UsageQuotaWindow? window(String key, String type, int minutes) {
      final raw = _map(reported[key]);
      final used = raw['used_percentage'];
      final resetsAt = instant(raw['resets_at']);
      if (used is! num || resetsAt == null) return null;
      // A window that ended is idle until Claude Code reports a new one.
      final ended = !resetsAt.isAfter(started);
      restarted = restarted || ended;
      return UsageQuotaWindow(
        limitId: 'claude',
        windowType: type,
        usedPercent: ended ? 0 : used.toDouble(),
        windowDurationMinutes: minutes,
        resetsAt: ended ? null : resetsAt,
      );
    }

    final windows = [
      ?window('five_hour', 'primary', primaryMinutes),
      ?window('seven_day', 'secondary', weeklyMinutes),
    ];
    final email = _map(read('.claude.json')['oauthAccount'])['emailAddress'];
    return UsageSnapshot(
      status: windows.isEmpty
          ? UsageRefreshStatus.partial
          : UsageRefreshStatus.success,
      startedAt: started,
      completedAt: _now(),
      planType: _readCredentials(profile)?.subscriptionType,
      accountEmail: email is String && email.isNotEmpty ? email : null,
      errorCode: UsageSnapshot.longLivedTokenCode,
      errorMessage: requestFailure != null
          ? 'No se actualizó: $requestFailure'
                '${windows.isEmpty || observedAt == null ? '' : ' · consumo del ${_shortDateTime(observedAt)}'}'
          : windows.isEmpty || observedAt == null
          ? 'Token de un año · usa Claude para ver el consumo'
          : restarted
          ? 'Token de un año · ventana reiniciada, sin uso nuevo visto'
          : 'Token de un año · consumo del ${_shortDateTime(observedAt)}',
      rateLimitsReadSucceeded: windows.isNotEmpty,
      windows: windows,
    );
  }

  static String _shortDateTime(DateTime instant) {
    final local = instant.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  /// Maps `/api/oauth/usage` onto the same primary/weekly windows as Codex.
  static List<UsageQuotaWindow> parseWindows(Map<String, dynamic> json) {
    UsageQuotaWindow? window(
      String key, {
      required String limitId,
      String? limitName,
      required String windowType,
      required int minutes,
    }) {
      final raw = _map(json[key]);
      final utilization = raw['utilization'];
      if (utilization is! num) return null;
      final resetsAt = raw['resets_at'];
      return UsageQuotaWindow(
        limitId: limitId,
        limitName: limitName,
        windowType: windowType,
        usedPercent: utilization.toDouble(),
        windowDurationMinutes: minutes,
        resetsAt: resetsAt is String
            ? DateTime.tryParse(resetsAt)?.toUtc()
            : null,
        reachedType: raw['locked_reason'] as String?,
      );
    }

    return [
      ?window(
        'five_hour',
        limitId: 'claude',
        windowType: 'primary',
        minutes: primaryMinutes,
      ),
      ?window(
        'seven_day',
        limitId: 'claude',
        windowType: 'secondary',
        minutes: weeklyMinutes,
      ),
      // Model-specific weekly caps only appear on plans that enforce them.
      ?window(
        'seven_day_opus',
        limitId: 'claude-opus',
        limitName: 'Opus',
        windowType: 'secondary',
        minutes: weeklyMinutes,
      ),
      ?window(
        'seven_day_sonnet',
        limitId: 'claude-sonnet',
        limitName: 'Sonnet',
        windowType: 'secondary',
        minutes: weeklyMinutes,
      ),
    ];
  }

  Future<ClaudeHttpResponse> _get(String path, Map<String, String> headers) =>
      (httpGet ?? _ioGet)(Uri.parse('$baseUrl$path'), headers, timeout);

  DateTime _now() => (now?.call() ?? DateTime.now()).toUtc();

  static _ClaudeCredentials? _readCredentials(Profile profile) {
    final profileHome = profile.profileHome;
    final root = p.join(profileHome, '.credentials.json');
    // A regular file in the runtime is a credential Claude Code replaced
    // after an `exec` that Nini Agents has not reconciled yet: it is newer.
    final pending = p.join(profileHome, '.runtime', '.credentials.json');
    final auth = p.join(profileHome, 'auth', '.credentials.json');
    final isolated =
        profile.kind == ProfileKind.isolated ||
        File(p.join(profileHome, '.isolated')).existsSync();
    // Isolated profiles point CLAUDE_CONFIG_DIR at the profile root directly;
    // schema-v2 overlay profiles keep credentials under auth/ with pending
    // updates in .runtime/.
    final candidates = isolated
        ? <({String path, bool authoritative})>[
            (path: root, authoritative: true),
            if (!FileSystemEntity.isLinkSync(pending))
              (path: pending, authoritative: false),
            (path: auth, authoritative: false),
          ]
        : <({String path, bool authoritative})>[
            if (!FileSystemEntity.isLinkSync(pending))
              (path: pending, authoritative: true),
            (path: auth, authoritative: false),
            (path: root, authoritative: false),
          ];

    for (final candidate in candidates) {
      final file = File(candidate.path);
      if (!file.existsSync() || file.lengthSync() == 0) continue;
      try {
        final decoded = _decode(file.readAsStringSync());
        final rawOauth = decoded['claudeAiOauth'];
        if (rawOauth is! Map) {
          if (candidate.authoritative) return null;
          continue;
        }
        final oauth = Map<String, dynamic>.from(rawOauth);
        final token = oauth['accessToken'];
        final hasToken = token is String && token.isNotEmpty;
        final refreshToken = oauth['refreshToken'];
        final hasRefreshToken =
            refreshToken is String && refreshToken.isNotEmpty;
        final loginEnded = oauth['loginEnded'];
        final rawExpiresAt = oauth['expiresAt'];
        // Claude Code marks an unrenewable login with `loginEnded`, or clears
        // both tokens and resets `expiresAt` to 0 when OAuth refresh fails.
        final ended =
            (loginEnded is String && loginEnded.isNotEmpty) ||
            (!hasToken &&
                !hasRefreshToken &&
                rawExpiresAt is num &&
                rawExpiresAt == 0);
        if (!hasToken && !ended) {
          if (candidate.authoritative) return null;
          continue;
        }
        DateTime? instant(Object? value) => value is num
            ? DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true)
            : null;
        return _ClaudeCredentials(
          accessToken: hasToken ? token : '',
          hasRefreshToken: hasRefreshToken,
          expiresAt: instant(rawExpiresAt),
          refreshExpiresAt: instant(oauth['refreshTokenExpiresAt']),
          loginEnded: ended,
          subscriptionType: oauth['subscriptionType'] as String?,
        );
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }

  static String? _planFromOrganization(Map<String, dynamic> organization) {
    final type = organization['organization_type'];
    if (type is! String || type.isEmpty) return null;
    return type.startsWith('claude_') ? type.substring(7) : type;
  }

  static Map<String, dynamic> _decode(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) throw const FormatException('Expected a JSON object');
    return Map<String, dynamic>.from(decoded);
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};
}

final class _ClaudeCredentials {
  const _ClaudeCredentials({
    required this.accessToken,
    required this.hasRefreshToken,
    required this.expiresAt,
    required this.refreshExpiresAt,
    required this.loginEnded,
    required this.subscriptionType,
  });

  final String accessToken;
  final bool hasRefreshToken;
  final DateTime? expiresAt;
  final DateTime? refreshExpiresAt;
  final bool loginEnded;
  final String? subscriptionType;

  bool accessExpired(DateTime now) =>
      loginEnded || (expiresAt != null && !expiresAt!.isAfter(now));

  /// Whether Claude Code can still renew the access token on its own.
  bool renewable(DateTime now) =>
      hasRefreshToken &&
      !loginEnded &&
      (refreshExpiresAt == null || refreshExpiresAt!.isAfter(now));
}

Future<ClaudeHttpResponse> _ioGet(
  Uri uri,
  Map<String, String> headers,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    return ClaudeHttpResponse(response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}
