import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/providers/antigravity/agy_browser_guard.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'puts a no-op xdg-open first in PATH and removes it on dispose',
    () async {
      final guard = await AgyBrowserGuard.create(isLinux: true);
      final environment = guard.environment({
        'MULTICLI_HOME': '/profiles',
      }, inheritedPath: '/usr/bin:/bin');

      expect(environment['MULTICLI_HOME'], '/profiles');
      final entries = environment['PATH']!.split(':');
      expect(entries.skip(1), ['/usr/bin', '/bin']);
      final shim = p.join(entries.first, 'xdg-open');
      final result = await Process.run(shim, [
        'https://accounts.google.com/o/oauth2/auth',
      ]);
      expect(result.exitCode, 0);
      expect(result.stdout, isEmpty);

      await guard.dispose();
      expect(Directory(entries.first).existsSync(), isFalse);
    },
    skip: Platform.isLinux ? false : 'Linux-only shim',
  );

  test('leaves the environment untouched outside Linux', () async {
    final guard = await AgyBrowserGuard.create(isLinux: false);
    final environment = {'MULTICLI_HOME': '/profiles'};
    expect(guard.environment(environment), same(environment));
    await guard.dispose();
  });
}
