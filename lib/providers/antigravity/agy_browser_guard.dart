import 'dart:io';

import 'package:nini_hub/core/process/process_runner.dart';
import 'package:path/path.dart' as p;

/// Keeps `agy` from opening the browser by itself.
///
/// `agy` invokes `xdg-open` when an OAuth sign-in is triggered. Nini Hub owns
/// opening the sign-in page once (and never during background usage probes), so
/// a PATH-first `xdg-open` that exits successfully keeps that single hand-off
/// in place.
final class AgyBrowserGuard {
  AgyBrowserGuard._(this._directory);

  final Directory? _directory;

  /// Best effort: if the shim cannot be prepared, `agy` keeps its own browser
  /// launch and the sign-in still works through Nini Hub.
  static Future<AgyBrowserGuard> create({bool? isLinux}) async {
    if (!(isLinux ?? Platform.isLinux)) return AgyBrowserGuard._(null);
    Directory? directory;
    try {
      directory = await Directory.systemTemp.createTemp('nini-hub-agy-');
      final shim = File(p.join(directory.path, 'xdg-open'));
      await shim.writeAsString('#!/bin/sh\nexit 0\n', flush: true);
      final chmod = await Process.run(
        ProcessRunner.resolveExecutable('chmod'),
        ['700', shim.path],
        runInShell: false,
      );
      if (chmod.exitCode != 0) throw FileSystemException('chmod', shim.path);
      return AgyBrowserGuard._(directory);
    } catch (_) {
      await _delete(directory);
      return AgyBrowserGuard._(null);
    }
  }

  /// [environment] with the shim directory first in `PATH`.
  Map<String, String> environment(
    Map<String, String> environment, {
    String? inheritedPath,
  }) {
    final directory = _directory;
    if (directory == null) return environment;
    final path =
        environment['PATH'] ?? inheritedPath ?? Platform.environment['PATH'];
    return {
      ...environment,
      'PATH': path == null || path.isEmpty
          ? directory.path
          : '${directory.path}:$path',
    };
  }

  Future<void> dispose() => _delete(_directory);

  static Future<void> _delete(Directory? directory) async {
    try {
      await directory?.delete(recursive: true);
    } catch (_) {
      // A leftover shim in the temp directory is harmless.
    }
  }
}
