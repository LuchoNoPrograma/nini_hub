import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/core/theme/app_theme.dart';
import 'package:nini_hub/features/accounts/domain/account.dart';
import 'package:nini_hub/features/accounts/presentation/accounts_view.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';

void main() {
  for (final kind in [ProfileKind.full, ProfileKind.deactivated]) {
    for (final principal in [false, true]) {
      for (final busy in [false, true]) {
        testWidgets('delete: $kind principal=$principal busy=$busy', (
          tester,
        ) async {
          final account = Account(
            profile: Profile(
              id: 'test',
              toolKey: 'codex',
              profileName: 'test',
              commandName: 'codex-test',
              displayName: 'Test',
              profileHome: '/synthetic/test',
              source: principal
                  ? ProfileSource.defaultProfile
                  : ProfileSource.multiCli,
              kind: kind,
              hasAuthFile: false,
              isAvailable: true,
              isFavorite: false,
            ),
            metadata: null,
            costShares: const [],
            currentCheck: null,
            currentWindows: const [],
            lastSuccessfulCheck: null,
            lastSuccessfulWindows: const [],
            resetCredits: null,
          );
          Account? deleted;
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark('cyan'),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 430,
                    height: 300,
                    child: AccountCard(
                      account: account,
                      refreshing: false,
                      compact: false,
                      accountBusy: false,
                      profileMutationBusy: busy,
                      onEditAccount: () async {},
                      onHeartbeat: (_) async {},
                      onRefresh: (_) async {},
                      onDeviceAuth: (_) async {},
                      onRenameProfile: (_) async {},
                      onDeleteProfile: (value) async {
                        deleted = value;
                      },
                      onLaunchAgent: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.byTooltip('Más acciones'));
          await tester.pumpAndSettle();
          final item = find.widgetWithText(
            PopupMenuItem<String>,
            'Eliminar perfil',
          );
          final enabled = !principal && !busy;
          expect(tester.widget<PopupMenuItem<String>>(item).enabled, enabled);
          await tester.tap(find.text('Eliminar perfil'));
          await tester.pumpAndSettle();
          expect(deleted, enabled ? same(account) : isNull);
        });
      }
    }
  }
}
