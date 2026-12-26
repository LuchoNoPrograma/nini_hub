import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/providers/antigravity/agy_browser_guard.dart';
import 'package:path/path.dart' as p;

final class AgyAuthLoginFailure implements Exception {
  const AgyAuthLoginFailure({
    required this.code,
    required this.message,
    this.diagnostic,
    this.actionUrl,
  });

  final String code;
  final String message;
  final String? diagnostic;

  /// Google page the user must visit to resolve the failure, if any.
  final String? actionUrl;

  @override
  String toString() => message;
}

final class AgyProcessLaunch {
  const AgyProcessLaunch({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.environment,
  });

  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final Map<String, String> environment;
}

abstract interface class AgyProcessHandle {
  Stream<List<int>> get stdout;

  Stream<List<int>> get stderr;

  Future<int> get exitCode;

  int get pid;

  void writeLine(String value);

  Future<void> closeStdin();

  bool kill(ProcessSignal signal);
}

typedef AgyProcessStarter =
    Future<AgyProcessHandle> Function(AgyProcessLaunch launch);
typedef AgyProcessTreeTerminator = Future<void> Function(int pid);

final class AgyProcessOutput {
  const AgyProcessOutput(this.exitCode, this.stdout, {this.stderr = ''});

  final int exitCode;
  final String stdout;
  final String stderr;
}

typedef AgyProcessRunner =
    Future<AgyProcessOutput> Function(AgyProcessLaunch launch);

/// Drives `agy acp --login` inside a Nini Agents profile.
///
/// Antigravity CLI prints a Google OAuth URL and waits for the user to paste
/// the authorization code (or full redirect URL) on stdin. A follow-up
/// `nini-agents exec` reconciles the saved token file into the profile's
/// canonical `auth/` directory and confirms the account can read its usage.
class AgyAuthLoginClient {
  const AgyAuthLoginClient({
    this.niniAgentsExecutable = 'nini-agents',
    this.urlTimeout = const Duration(seconds: 30),
    this.confirmTimeout = const Duration(seconds: 45),
    this.processStarter,
    this.processTreeTerminator,
    this.processRunner,
    this.isWindows,
  });

  final String niniAgentsExecutable;
  final Duration urlTimeout;
  final Duration confirmTimeout;
  final AgyProcessStarter? processStarter;
  final AgyProcessTreeTerminator? processTreeTerminator;
  final AgyProcessRunner? processRunner;
  final bool? isWindows;

  Future<AgyAuthLoginSession> start(Profile profile) async {
    if (!Directory(profile.profileHome).existsSync()) {
      throw const AgyAuthLoginFailure(
        code: 'PROFILE_MISSING',
        message: 'La carpeta del perfil no existe.',
      );
    }
    final AgyProcessHandle process;
    try {
      process = await (processStarter ?? _startAgyProcess)(
        _processLaunch(profile, const ['acp', '--login']),
      );
    } on ProcessException catch (error) {
      throw AgyAuthLoginFailure(
        code: 'NINI_AGENTS_NOT_FOUND',
        message: 'No se encontró el ejecutable de Nini Agents.',
        diagnostic: error.message,
      );
    }
    final session = AgyAuthLoginSession._(
      process: process,
      processTreeTerminator:
          processTreeTerminator ?? _terminateWindowsProcessTree,
      isWindows: isWindows ?? Platform.isWindows,
      confirmLogin: () => _confirmLogin(profile),
    );
    try {
      await session._waitForUrl(urlTimeout);
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  // `nini-agents exec` replaces itself with `agy`, so the new token file stays
  // in `.runtime` until the next `exec` reconciles it into `auth/`. Running a
  // quick `/usage` read reconciles the credential and confirms the login stuck.
  Future<bool> _confirmLogin(Profile profile) async {
    final AgyProcessOutput result;
    try {
      result =
          await (processRunner ??
                  (launch) => _runAgyProcess(launch, confirmTimeout))(
                _processLaunch(profile, const [
                  '-p',
                  '/usage',
                  '--output-format',
                  'json',
                ]),
              )
              .timeout(confirmTimeout);
    } on TimeoutException {
      throw const AgyAuthLoginFailure(
        code: 'AGY_LOGIN_CONFIRM_TIMEOUT',
        message:
            'Antigravity CLI terminó el acceso, pero no confirmó la sesión a tiempo.',
      );
    } on ProcessException catch (error) {
      throw AgyAuthLoginFailure(
        code: 'NINI_AGENTS_NOT_FOUND',
        message: 'No se encontró el ejecutable de Nini Agents.',
        diagnostic: error.message,
      );
    }
    if (isAuthenticatedUsageOutput(result.stdout)) return true;
    final notEligible = eligibilityFailure(
      '${result.stderr}\n${result.stdout}',
    );
    if (notEligible != null) throw notEligible;
    throw AgyAuthLoginFailure(
      code: 'AGY_LOGIN_UNCONFIRMED',
      message: withReason(
        'Antigravity CLI terminó, pero el perfil no quedó con la sesión iniciada',
        result.stderr,
      ),
      diagnostic: cleanOutput('${result.stdout}\n${result.stderr}'),
    );
  }

  /// Checks whether `agy -p /usage --output-format json` returned a valid
  /// authenticated usage payload.
  static bool isAuthenticatedUsageOutput(String output) {
    final start = output.indexOf('{');
    final end = output.lastIndexOf('}');
    if (start < 0 || end <= start) return false;
    try {
      final decoded = jsonDecode(output.substring(start, end + 1));
      if (decoded is! Map) return false;
      final command = decoded['command'];
      return decoded['status'] == 'SUCCESS' &&
          command is Map &&
          command['name'] == 'usage';
    } on FormatException {
      return false;
    }
  }

  AgyProcessLaunch _processLaunch(Profile profile, List<String> agyArguments) {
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
        ...agyArguments,
      ],
      workingDirectory: profileHome,
      environment: {'MULTICLI_HOME': p.dirname(toolDirectory)},
    );
  }

  /// Extracts the Google OAuth URL printed by `agy acp --login`.
  static String? parseAuthorizationUrl(String output) {
    final match = RegExp(
      r'https://accounts\.google\.com/[^\s\x07\x1b]+(?=[\s\x07\x1b])',
    ).firstMatch(output);
    return match?.group(0);
  }

  /// Removes terminal escapes and links from CLI output before showing it.
  static String cleanOutput(String output) {
    var cleaned = output
        .replaceAll(RegExp(r'\x1b\][^\x07\x1b]*(\x07|\x1b\\)'), '')
        .replaceAll(RegExp(r'\x1b\[[0-9;?]*[A-Za-z]'), '')
        .replaceAll(RegExp(r'https://\S+'), '[enlace]');
    final home = Platform.environment['HOME'];
    if (home != null && home.length > 1) {
      cleaned = cleaned.replaceAll(home, '~');
    }
    return cleaned.trim();
  }

  /// Google accepted the sign-in but has not enabled Antigravity for the
  /// account yet; it asks the user to verify the account in the browser.
  static AgyAuthLoginFailure? eligibilityFailure(String output) {
    final lower = output.toLowerCase();
    if (!lower.contains('eligibility check failed') &&
        !lower.contains('not eligible for antigravity')) {
      return null;
    }
    final url = RegExp(
      r'https://accounts\.google\.com/[^\s"\\]+',
    ).firstMatch(output)?.group(0);
    return AgyAuthLoginFailure(
      code: 'AGY_ACCOUNT_NOT_ELIGIBLE',
      message: url == null
          ? 'Google todavía no habilita Antigravity para esta cuenta. '
                'Verifica la cuenta en Google o usa otra cuenta personal.'
          : 'Google todavía no habilita Antigravity para esta cuenta. '
                'Copia o abre el enlace de verificación en el navegador que '
                'prefieras, complétala y vuelve a intentarlo, o usa otra '
                'cuenta personal.',
      actionUrl: url,
    );
  }

  /// Appends the last line `agy` printed (usually `Error: ...`) to [message].
  static String withReason(String message, String output) {
    final lines = cleanOutput(output)
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && line != '[enlace]');
    if (lines.isEmpty) return '$message.';
    var reason = lines.last.replaceFirst(
      RegExp(r'^error:\s*', caseSensitive: false),
      '',
    );
    if (reason.length > 160) reason = '${reason.substring(0, 160)}…';
    return '$message: $reason.';
  }
}

class AgyAuthLoginSession {
  AgyAuthLoginSession._({
    required this.process,
    required this.processTreeTerminator,
    required this.isWindows,
    required this.confirmLogin,
  }) {
    _stdoutSubscription = process.stdout
        .transform(utf8.decoder)
        .listen(_onOutput, onError: (_) {});
    _stderrSubscription = process.stderr
        .transform(utf8.decoder)
        .listen(_onOutput, onError: (_) {});
  }

  final AgyProcessHandle process;
  final AgyProcessTreeTerminator processTreeTerminator;
  final bool isWindows;
  final Future<bool> Function() confirmLogin;
  late final StreamSubscription<String> _stdoutSubscription;
  late final StreamSubscription<String> _stderrSubscription;
  final _output = StringBuffer();
  final _url = Completer<String>();
  String? _verificationUrl;
  bool _closed = false;
  bool _cancelled = false;
  Future<void>? _closeFuture;

  String get verificationUrl => _verificationUrl ?? '';

  void _onOutput(String chunk) {
    _output.write(chunk);
    if (_url.isCompleted) return;
    final url = AgyAuthLoginClient.parseAuthorizationUrl(_output.toString());
    if (url == null) return;
    _verificationUrl = url;
    _url.complete(url);
  }

  Future<void> _waitForUrl(Duration timeout) async {
    final exited = process.exitCode.then<String?>((_) => null);
    final String? url;
    try {
      url = await Future.any<String?>([_url.future, exited]).timeout(timeout);
    } on TimeoutException {
      throw AgyAuthLoginFailure(
        code: 'AGY_LOGIN_TIMEOUT',
        message: 'Antigravity CLI no devolvió el enlace de acceso a tiempo.',
        diagnostic: _diagnostic(),
      );
    }
    if (url == null) {
      throw AgyAuthLoginFailure(
        code: 'AGY_LOGIN_FAILED',
        message: AgyAuthLoginClient.withReason(
          'Antigravity CLI terminó antes de mostrar el enlace de acceso',
          _output.toString(),
        ),
        diagnostic: _diagnostic(),
      );
    }
  }

  /// Sends the authorization code or callback URL shown after Google sign-in.
  Future<void> submitCode(String code) async {
    final value = code.trim();
    if (value.isEmpty) {
      throw const AgyAuthLoginFailure(
        code: 'EMPTY_AUTH_CODE',
        message: 'Pega el código o la URL que muestra la página de Google.',
      );
    }
    if (_closed) {
      throw const AgyAuthLoginFailure(
        code: 'AGY_LOGIN_CLOSED',
        message: 'El proceso de acceso de Antigravity CLI ya se cerró.',
      );
    }
    process.writeLine(value);
  }

  Future<bool> waitForCompletion({
    Duration timeout = const Duration(minutes: 10),
  }) async {
    try {
      final exitCode = await process.exitCode.timeout(timeout);
      await Future<void>.delayed(Duration.zero);
      if (exitCode == 0) return await confirmLogin();
      if (_cancelled) return false;
      throw AgyAuthLoginFailure(
        code: 'DEVICE_AUTH_FAILED',
        message: AgyAuthLoginClient.withReason(
          'Antigravity CLI no pudo completar el acceso',
          _output.toString(),
        ),
        diagnostic: _diagnostic(),
      );
    } on TimeoutException {
      throw const AgyAuthLoginFailure(
        code: 'DEVICE_AUTH_TIMEOUT',
        message:
            'Antigravity CLI no confirmó el acceso dentro del tiempo disponible.',
      );
    } finally {
      await close();
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    await close();
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closed = true;
    try {
      await process.closeStdin();
    } catch (_) {}
    if (!await _waitForExit(const Duration(milliseconds: 200))) {
      if (isWindows) {
        try {
          await processTreeTerminator(process.pid);
        } catch (_) {
          process.kill(ProcessSignal.sigkill);
        }
      } else {
        process.kill(ProcessSignal.sigterm);
      }
      if (!await _waitForExit(const Duration(seconds: 2))) {
        process.kill(ProcessSignal.sigkill);
      }
    }
    await _stdoutSubscription.cancel();
    await _stderrSubscription.cancel();
  }

  Future<bool> _waitForExit(Duration timeout) async {
    try {
      await process.exitCode.timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    } catch (_) {
      return true;
    }
  }

  String _diagnostic() {
    final cleaned = AgyAuthLoginClient.cleanOutput(_output.toString());
    return cleaned.length <= 400
        ? cleaned
        : cleaned.substring(cleaned.length - 400);
  }
}

Future<AgyProcessHandle> _startAgyProcess(AgyProcessLaunch launch) async {
  final guard = await AgyBrowserGuard.create();
  try {
    final process = await Process.start(
      ProcessRunner.resolveExecutable(launch.executable),
      launch.arguments,
      workingDirectory: launch.workingDirectory,
      environment: guard.environment(launch.environment),
      includeParentEnvironment: true,
      runInShell: false,
    );
    unawaited(process.exitCode.whenComplete(guard.dispose));
    return _IoAgyProcessHandle(process);
  } catch (_) {
    await guard.dispose();
    rethrow;
  }
}

Future<AgyProcessOutput> _runAgyProcess(
  AgyProcessLaunch launch,
  Duration timeout,
) async {
  final guard = await AgyBrowserGuard.create();
  try {
    return await _runGuardedAgyProcess(launch, timeout, guard);
  } finally {
    await guard.dispose();
  }
}

Future<AgyProcessOutput> _runGuardedAgyProcess(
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

Future<void> _terminateWindowsProcessTree(int pid) async {
  await Process.run(ProcessRunner.resolveExecutable('taskkill'), [
    '/PID',
    '$pid',
    '/T',
    '/F',
  ], runInShell: false);
}

final class _IoAgyProcessHandle implements AgyProcessHandle {
  const _IoAgyProcessHandle(this._process);

  final Process _process;

  @override
  int get pid => _process.pid;

  @override
  Stream<List<int>> get stderr => _process.stderr;

  @override
  Stream<List<int>> get stdout => _process.stdout;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  Future<void> closeStdin() => _process.stdin.close();

  @override
  bool kill(ProcessSignal signal) => _process.kill(signal);

  @override
  void writeLine(String value) => _process.stdin.writeln(value);
}
