import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/providers/antigravity/agy_auth_login_client.dart';
import 'package:nini_hub/providers/antigravity/agy_browser_guard.dart';
import 'package:path/path.dart' as p;

final class AgyHttpResponse {
  const AgyHttpResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

typedef AgyHttpGet =
    Future<AgyHttpResponse> Function(
      Uri uri,
      Map<String, String> headers,
      Duration timeout,
    );

typedef AgyHttpPost =
    Future<AgyHttpResponse> Function(
      Uri uri,
      Map<String, String> headers,
      String body,
      Duration timeout,
    );

/// Reads Antigravity CLI quota by running `agy -p /usage --output-format json`
/// inside the profile's Nini Agents runtime.
///
/// Antigravity CLI owns its OAuth token lifecycle. Before starting `agy`, this
/// client checks that the profile actually has a non-empty credential file so
/// unlinked profiles fail fast without triggering interactive OAuth prompts.
class AgyUsageClient {
  const AgyUsageClient({
    this.niniAgentsExecutable = 'nini-agents',
    this.timeout = const Duration(seconds: 45),
    this.userInfoTimeout = const Duration(seconds: 5),
    this.userInfoUri = 'https://www.googleapis.com/oauth2/v2/userinfo',
    this.loadCodeAssistUris = const [
      'https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist',
      'https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist',
    ],
    this.cloudCodeUserAgent = 'antigravity/1.5.27',
    this.processRunner,
    this.httpGet,
    this.httpPost,
    this.now,
  });

  final String niniAgentsExecutable;
  final Duration timeout;
  final Duration userInfoTimeout;
  final String userInfoUri;
  final List<String> loadCodeAssistUris;
  final String cloudCodeUserAgent;
  final AgyProcessRunner? processRunner;
  final AgyHttpGet? httpGet;
  final AgyHttpPost? httpPost;
  final DateTime Function()? now;

  static const fiveHourMinutes = 300;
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
    if (!_hasCredentialFile(profile.profileHome)) {
      return failure(
        UsageRefreshStatus.authRequired,
        'AUTH_REQUIRED',
        'Vincula la cuenta de Antigravity para consultar su uso.',
      );
    }

    final AgyProcessLaunch launch;
    try {
      launch = _processLaunch(profile);
    } on AgyAuthLoginFailure catch (error) {
      return failure(UsageRefreshStatus.error, error.code, error.message);
    }

    try {
      final result =
          await (processRunner ??
                  (launch) => _runUsageProcess(launch, timeout))(launch)
              .timeout(timeout);
      final combined = '${result.stdout}\n${result.stderr}';
      if (_looksUnauthenticated(combined)) {
        return failure(
          UsageRefreshStatus.authRequired,
          'TOKEN_EXPIRED',
          'La sesión de Antigravity terminó. Vuelve a vincular la cuenta.',
        );
      }
      if (AgyAuthLoginClient.eligibilityFailure(combined) != null) {
        return failure(
          UsageRefreshStatus.error,
          'AGY_ACCOUNT_NOT_ELIGIBLE',
          'Google todavía no habilita Antigravity para esta cuenta. '
              'Verifícala en Google y vuelve a vincularla.',
        );
      }
      if (_looksRateLimited(combined)) {
        return failure(
          UsageRefreshStatus.unavailable,
          'RATE_LIMITED',
          'Antigravity limitó las consultas de uso. Intenta de nuevo en unos minutos.',
        );
      }
      if (_looksLikeNetworkError(combined) &&
          _extractJsonObject(result.stdout) == null) {
        return failure(
          UsageRefreshStatus.error,
          'NETWORK_ERROR',
          'Sin conexión con Antigravity. Revisa tu conexión e intenta de nuevo.',
        );
      }
      final payload = _extractJsonObject(result.stdout);
      if (payload == null) {
        if (result.exitCode != 0) {
          return failure(
            UsageRefreshStatus.error,
            'PROCESS_EXIT_${result.exitCode}',
            'Antigravity CLI falló al consultar la cuota (código ${result.exitCode}).',
          );
        }
        return failure(
          UsageRefreshStatus.error,
          'PROTOCOL_ERROR',
          'Antigravity CLI devolvió una respuesta de uso que no se pudo leer.',
        );
      }
      if (payload['status'] != 'SUCCESS') {
        return failure(
          UsageRefreshStatus.error,
          'USAGE_FAILED',
          'Antigravity CLI no pudo completar la consulta de uso.',
        );
      }
      final windows = parseWindows(payload);
      final identity = await _resolveAccountIdentity(
        profile.profileHome,
        usagePayload: payload,
      );
      return UsageSnapshot(
        status: windows.isEmpty
            ? UsageRefreshStatus.partial
            : UsageRefreshStatus.success,
        startedAt: started,
        completedAt: _now(),
        planType: identity.planType,
        accountEmail: identity.email,
        accountDisplayName: identity.displayName,
        errorCode: windows.isEmpty ? 'PARTIAL_METADATA' : null,
        errorMessage: windows.isEmpty
            ? 'Antigravity CLI no devolvió ventanas de uso.'
            : null,
        rateLimitsReadSucceeded: windows.isNotEmpty,
        windows: windows,
      );
    } on TimeoutException {
      return failure(
        UsageRefreshStatus.timeout,
        'TIMEOUT',
        'Antigravity CLI no respondió a tiempo.',
      );
    } on ProcessException {
      return failure(
        UsageRefreshStatus.unavailable,
        'NINI_AGENTS_NOT_FOUND',
        'No se encontró el ejecutable de Nini Agents o Antigravity CLI.',
      );
    } on FormatException {
      return failure(
        UsageRefreshStatus.error,
        'PROTOCOL_ERROR',
        'Antigravity CLI devolvió una respuesta de uso que no se pudo leer.',
      );
    }
  }

  /// Maps `command.data.groups[].buckets[]` from `agy -p /usage --output-format json`
  /// onto Nini Hub quota windows, ordering shorter windows (`5h`) before longer
  /// (`weekly`) within each group to match Codex and Claude Code cards.
  static List<UsageQuotaWindow> parseWindows(Map<String, dynamic> payload) {
    final command = _map(payload['command']);
    final data = _map(command['data']);
    final rawGroups = data['groups'];
    if (rawGroups is! List) return const [];

    final windows = <UsageQuotaWindow>[];
    for (final rawGroup in rawGroups) {
      final group = _map(rawGroup);
      final groupName = (group['name'] as String?)?.trim() ?? '';
      final rawBuckets = group['buckets'];
      if (rawBuckets is! List) continue;
      final (:limitId, :limitName) = _groupIdentity(groupName, rawBuckets);

      final groupWindows = <UsageQuotaWindow>[];
      for (final rawBucket in rawBuckets) {
        final bucket = _map(rawBucket);
        final remaining = bucket['remaining_fraction'];
        if (remaining is! num) continue;
        final windowKey = (bucket['window'] as String?)?.trim().toLowerCase();
        final windowInfo = _windowSpec(windowKey);
        if (windowInfo == null) continue;
        final usedPercent =
            ((1.0 - remaining.toDouble()).clamp(0.0, 1.0)) * 100.0;
        final resetsAt = _parseResetTime(bucket['reset_time']);
        groupWindows.add(
          UsageQuotaWindow(
            limitId: limitId,
            limitName: limitName,
            windowType: windowInfo.windowType,
            usedPercent: usedPercent,
            windowDurationMinutes: windowInfo.minutes,
            resetsAt: resetsAt,
          ),
        );
      }
      groupWindows.sort(
        (left, right) => (left.windowDurationMinutes ?? 0).compareTo(
          right.windowDurationMinutes ?? 0,
        ),
      );
      windows.addAll(groupWindows);
    }
    return windows;
  }

  /// Extracts a human-readable plan label from a `v1internal:loadCodeAssist`
  /// response (`paidTier` preferred over `currentTier`).
  static String? parsePlanType(Map<String, dynamic> payload) {
    final paid = _parseTier(_map(payload['paidTier']), isPaid: true);
    if (paid != null) return paid;
    final current = _parseTier(_map(payload['currentTier']), isPaid: false);
    if (current != null) return current;
    final userTier = _parseTier(_map(payload['userTier']), isPaid: false);
    if (userTier != null) return userTier;
    return null;
  }

  static String? _parseUsagePayloadPlan(Map<String, dynamic> payload) {
    final data = _map(_map(payload['command'])['data']);
    return parsePlanType(data) ??
        _nonEmpty(data['plan_type']) ??
        _nonEmpty(data['planType']) ??
        _nonEmpty(data['tier']);
  }

  static String? _parseTier(Map<String, dynamic> tier, {required bool isPaid}) {
    if (tier.isEmpty) return null;
    final id = _nonEmpty(tier['id'])?.toLowerCase();
    final name = _nonEmpty(tier['name']);
    final lowerName = name?.toLowerCase();
    final genericName =
        lowerName == null ||
        lowerName == 'antigravity' ||
        lowerName == 'gemini code assist' ||
        lowerName == 'gemini code assist for individuals';
    if (!genericName) return name;
    return switch (id) {
      'g1-pro-tier' => 'Google AI Pro',
      'g1-ultra-tier' => 'Google AI Ultra',
      'g1-plus-tier' => 'Google AI Plus',
      'free-tier' => 'Free',
      'standard-tier' => 'Standard',
      'legacy-tier' => 'Legacy',
      _ => isPaid ? (name ?? id) : (id ?? name),
    };
  }

  /// Extracts non-secret account identity (`email`, `displayName`) from a
  /// decoded `antigravity-oauth-token` JSON object (including `id_token` JWT
  /// claims) without exposing any token value.
  static _AgyAccountIdentity _parseLocalIdentity(Map<String, dynamic> json) {
    final nested = _map(json['token']);
    String? email =
        _nonEmpty(json['email']) ??
        _nonEmpty(json['id_token_email']) ??
        _nonEmpty(nested['email']);
    String? displayName =
        _nonEmpty(json['name']) ??
        _nonEmpty(json['display_name']) ??
        _nonEmpty(nested['name']);

    final idToken =
        _nonEmpty(json['id_token']) ?? _nonEmpty(nested['id_token']);
    if (idToken != null) {
      final claims = _decodeJwtPayload(idToken);
      email ??= _nonEmpty(claims['email']);
      displayName ??= _nonEmpty(claims['name']);
    }

    final accessToken =
        _nonEmpty(json['access_token']) ?? _nonEmpty(nested['access_token']);
    return _AgyAccountIdentity(
      email: email,
      displayName: displayName,
      accessToken: accessToken,
    );
  }

  Future<_AgyAccountIdentity> _resolveAccountIdentity(
    String profileHome, {
    Map<String, dynamic> usagePayload = const {},
  }) async {
    final payloadPlan = _parseUsagePayloadPlan(usagePayload);
    final file = _findCredentialFile(profileHome);
    if (file == null) return _AgyAccountIdentity(planType: payloadPlan);
    _AgyAccountIdentity local;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return _AgyAccountIdentity(planType: payloadPlan);
      local = _parseLocalIdentity(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return _AgyAccountIdentity(planType: payloadPlan);
    }
    final accessToken = local.accessToken;
    if (accessToken == null) {
      return _AgyAccountIdentity(
        email: local.email,
        displayName: local.displayName,
        planType: payloadPlan,
      );
    }
    final userInfoFuture = local.email == null
        ? _fetchUserInfo(accessToken)
        : Future<({String? email, String? displayName})?>.value(null);
    final planFuture = payloadPlan != null
        ? Future<String?>.value(payloadPlan)
        : _fetchPlanType(accessToken);
    final userInfo = await userInfoFuture;
    final planType = await planFuture;
    return _AgyAccountIdentity(
      email: userInfo?.email ?? local.email,
      displayName: userInfo?.displayName ?? local.displayName,
      planType: planType,
    );
  }

  Future<({String? email, String? displayName})?> _fetchUserInfo(
    String accessToken,
  ) async {
    try {
      final response = await (httpGet ?? _ioGet)(Uri.parse(userInfoUri), {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
      }, userInfoTimeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      return (
        email: _nonEmpty(map['email']),
        displayName: _nonEmpty(map['name']),
      );
    } catch (_) {
      // Metadata enrichment is best-effort and must never fail a quota read.
      return null;
    }
  }

  Future<String?> _fetchPlanType(String accessToken) async {
    const requestBody = '{"metadata":{"ideType":"ANTIGRAVITY"}}';
    final headers = {
      'Authorization': 'Bearer $accessToken',
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': cloudCodeUserAgent,
    };
    for (final rawUri in loadCodeAssistUris) {
      try {
        final response = await (httpPost ?? _ioPost)(
          Uri.parse(rawUri),
          headers,
          requestBody,
          userInfoTimeout,
        );
        if (response.statusCode != 200) continue;
        final decoded = jsonDecode(response.body);
        if (decoded is! Map) continue;
        final plan = parsePlanType(Map<String, dynamic>.from(decoded));
        if (plan != null) return plan;
      } catch (_) {
        // Plan enrichment is best-effort and must never fail a quota read.
      }
    }
    return null;
  }

  static Map<String, dynamic> _decodeJwtPayload(String jwt) {
    final parts = jwt.split('.');
    if (parts.length < 2) return const {};
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } catch (_) {
      return const {};
    }
  }

  static ({String limitId, String? limitName}) _groupIdentity(
    String groupName,
    List<dynamic> rawBuckets,
  ) {
    final lower = groupName.toLowerCase();
    if (lower.contains('gemini')) {
      return (limitId: 'antigravity', limitName: 'Gemini');
    }
    if (lower.contains('claude') || lower.contains('gpt')) {
      return (limitId: 'antigravity-3p', limitName: 'Claude y GPT');
    }
    for (final rawBucket in rawBuckets) {
      final id = (_map(rawBucket)['id'] as String?)?.trim().toLowerCase() ?? '';
      if (id.startsWith('gemini-')) {
        return (limitId: 'antigravity', limitName: 'Gemini');
      }
      if (id.startsWith('3p-')) {
        return (limitId: 'antigravity-3p', limitName: 'Claude y GPT');
      }
    }
    final slug = lower
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return (
      limitId: slug.isEmpty ? 'antigravity' : 'antigravity-$slug',
      limitName: groupName.isEmpty ? 'Antigravity' : groupName,
    );
  }

  static ({String windowType, int minutes})? _windowSpec(String? window) =>
      switch (window) {
        '5h' => (windowType: 'primary', minutes: fiveHourMinutes),
        'weekly' => (windowType: 'secondary', minutes: weeklyMinutes),
        _ => null,
      };

  static DateTime? _parseResetTime(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(raw.trim())?.toUtc();
    // Antigravity emits Unix epoch zero (`1970-01-01T00:00:00Z`) for untouched
    // buckets whose quota window has not started yet.
    if (parsed == null || parsed.millisecondsSinceEpoch <= 0) return null;
    return parsed;
  }

  static bool _looksUnauthenticated(String output) =>
      output.contains('Authentication required') ||
      output.contains('accounts.google.com/o/oauth2/auth') ||
      output.contains('You are not logged into Antigravity');

  static bool _looksRateLimited(String output) {
    final lower = output.toLowerCase();
    return lower.contains('resource_exhausted') ||
        lower.contains('too many requests') ||
        lower.contains('rate limit') ||
        RegExp(r'\b429\b').hasMatch(lower);
  }

  static bool _looksLikeNetworkError(String output) {
    final lower = output.toLowerCase();
    return lower.contains('dial tcp') ||
        lower.contains('no such host') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('network is unreachable') ||
        lower.contains('failed host lookup') ||
        lower.contains('tls handshake') ||
        lower.contains('i/o timeout');
  }

  static bool _hasCredentialFile(String profileHome) =>
      _findCredentialFile(profileHome) != null;

  static File? _findCredentialFile(String profileHome) {
    final pending = p.join(
      profileHome,
      '.runtime',
      '.gemini',
      'antigravity-cli',
      'antigravity-oauth-token',
    );
    for (final path in [
      if (!FileSystemEntity.isLinkSync(pending)) pending,
      p.join(profileHome, 'auth', 'antigravity-oauth-token'),
      p.join(profileHome, 'antigravity-oauth-token'),
    ]) {
      final file = File(path);
      if (file.existsSync() && file.lengthSync() > 0) return file;
    }
    return null;
  }

  AgyProcessLaunch _processLaunch(Profile profile) {
    final profileHome = p.normalize(p.absolute(profile.profileHome));
    final provider = profileProvider(profile.toolKey);
    final toolDirectory = p.dirname(profileHome);
    if (profile.source != ProfileSource.multiCli ||
        p.basename(toolDirectory) != provider.multiCliTool) {
      throw const AgyAuthLoginFailure(
        code: 'INVALID_PROFILE_HOME',
        message: 'La ubicación del perfil no coincide con su herramienta.',
      );
    }
    return AgyProcessLaunch(
      executable: niniAgentsExecutable,
      arguments: [
        'exec',
        provider.profileSpec(profile.profileName),
        '--',
        '-p',
        '/usage',
        '--output-format',
        'json',
      ],
      workingDirectory: profileHome,
      environment: {'MULTICLI_HOME': p.dirname(toolDirectory)},
    );
  }

  DateTime _now() => (now?.call() ?? DateTime.now()).toUtc();

  static Map<String, dynamic>? _extractJsonObject(String output) {
    final start = output.indexOf('{');
    final end = output.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    final decoded = jsonDecode(output.substring(start, end + 1));
    if (decoded is! Map) throw const FormatException('Expected a JSON object');
    return Map<String, dynamic>.from(decoded);
  }

  static String? _nonEmpty(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};
}

final class _AgyAccountIdentity {
  const _AgyAccountIdentity({
    this.email,
    this.displayName,
    this.planType,
    this.accessToken,
  });

  final String? email;
  final String? displayName;
  final String? planType;
  final String? accessToken;
}

Future<AgyHttpResponse> _ioGet(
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
    return AgyHttpResponse(response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

Future<AgyHttpResponse> _ioPost(
  Uri uri,
  Map<String, String> headers,
  String body,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.postUrl(uri).timeout(timeout);
    headers.forEach(request.headers.set);
    request.write(body);
    final response = await request.close().timeout(timeout);
    final responseBody = await response
        .transform(utf8.decoder)
        .join()
        .timeout(timeout);
    return AgyHttpResponse(response.statusCode, responseBody);
  } finally {
    client.close(force: true);
  }
}

Future<AgyProcessOutput> _runUsageProcess(
  AgyProcessLaunch launch,
  Duration timeout,
) async {
  // An expired token makes `agy` start OAuth and open the browser by itself.
  final guard = await AgyBrowserGuard.create();
  try {
    return await _runGuardedUsageProcess(launch, timeout, guard);
  } finally {
    await guard.dispose();
  }
}

Future<AgyProcessOutput> _runGuardedUsageProcess(
  AgyProcessLaunch launch,
  Duration timeout,
  AgyBrowserGuard guard,
) async {
  final process = await Process.start(
    ProcessRunner.resolveExecutable(launch.executable),
    launch.arguments,
    workingDirectory: launch.workingDirectory,
    environment: guard.environment(launch.environment),
    includeParentEnvironment: true,
    runInShell: false,
  );
  await process.stdin.close();
  final stdoutBuffer = StringBuffer();
  final stderrBuffer = StringBuffer();
  var abortedForAuth = false;
  void checkAuthPrompt(String chunk, StringBuffer target) {
    target.write(chunk);
    if (abortedForAuth) return;
    final text = target.toString();
    if (text.contains('Authentication required') ||
        text.contains('accounts.google.com/o/oauth2/auth')) {
      abortedForAuth = true;
      process.kill(ProcessSignal.sigterm);
    }
  }

  final stdoutDone = process.stdout
      .transform(utf8.decoder)
      .listen((chunk) => checkAuthPrompt(chunk, stdoutBuffer), onError: (_) {})
      .asFuture<void>();
  final stderrDone = process.stderr
      .transform(utf8.decoder)
      .listen((chunk) => checkAuthPrompt(chunk, stderrBuffer), onError: (_) {})
      .asFuture<void>();
  try {
    final exitCode = await process.exitCode.timeout(timeout);
    await Future.wait([
      stdoutDone,
      stderrDone,
    ]).timeout(const Duration(seconds: 2), onTimeout: () => const []);
    return AgyProcessOutput(
      exitCode,
      stdoutBuffer.toString(),
      stderr: stderrBuffer.toString(),
    );
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    rethrow;
  }
}
