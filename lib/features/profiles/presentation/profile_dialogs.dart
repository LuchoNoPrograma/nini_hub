import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nini_hub/features/profiles/application/profile_management.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_failure.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/profiles/presentation/controllers/profiles_controller.dart';
import 'package:nini_hub/features/profiles/presentation/profile_provider_icon.dart';
import 'package:nini_hub/features/profiles/presentation/state/profiles_state.dart';
import 'package:url_launcher/url_launcher.dart';

typedef ProfilesStateReader = ProfilesState Function();

Future<Profile?> showCreateProfileDialog(
  BuildContext context, {
  required Future<Profile?> Function(CreateProfileCommand) create,
  required String? Function() readError,
  String? Function()? readActionUrl,
}) => showDialog<Profile>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CreateProfileDialog(
    create: create,
    readError: readError,
    readActionUrl: readActionUrl,
  ),
);

Future<Profile?> showRenameProfileDialog(
  BuildContext context, {
  required ProfilesController controller,
  required ProfilesStateReader readState,
  required String profileId,
  required String toolKey,
  required String profileName,
}) {
  controller.clearFailure();
  return showDialog<Profile>(
    context: context,
    // Closing by the barrier while the engine works would drop the result of a
    // rename that still completes.
    barrierDismissible: false,
    builder: (_) => _RenameProfileDialog(
      controller: controller,
      readState: readState,
      profileId: profileId,
      toolKey: toolKey,
      profileName: profileName,
    ),
  );
}

Future<bool> showDeleteProfileDialog(
  BuildContext context, {
  required ProfilesController controller,
  required ProfilesStateReader readState,
  required String profileId,
  required String displayName,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        Icons.delete_outline,
        color: Theme.of(context).colorScheme.error,
      ),
      title: Text('Eliminar $displayName'),
      content: const SizedBox(
        width: 430,
        child: Text(
          'Nini Hub eliminará el perfil y su credencial local. El historial '
          'de esta aplicación también se borrará. Esta acción no cierra ni cancela '
          'ninguna suscripción.',
        ),
      ),
      actions: [
        TextButton(
          // A destructive confirmation starts on the safe choice.
          autofocus: true,
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Eliminar perfil'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;

  // Captured before the wait: the dialog is already closed, so the user can
  // leave this section and the failure must still be reported.
  final messenger = ScaffoldMessenger.of(context);
  controller.clearFailure();
  final deleted = await controller.delete(DeleteProfileCommand(profileId));
  if (!deleted) {
    final message = readState().errorMessage;
    messenger.showSnackBar(
      SnackBar(
        content: Text(message ?? 'Ya hay una operación de perfiles en curso.'),
      ),
    );
  }
  return deleted;
}

class _CreateProfileDialog extends StatefulWidget {
  const _CreateProfileDialog({
    required this.create,
    required this.readError,
    this.readActionUrl,
  });
  final Future<Profile?> Function(CreateProfileCommand) create;
  final String? Function() readError;
  final String? Function()? readActionUrl;
  @override
  State<_CreateProfileDialog> createState() => _CreateProfileDialogState();
}

class _CreateProfileDialogState extends State<_CreateProfileDialog> {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final displayName = TextEditingController();
  bool customDisplayName = false;
  String toolKey = 'codex';
  ProfileSetupMode setupMode = ProfileSetupMode.shared;
  bool saving = false;
  String? error;
  String? errorActionUrl;

  @override
  void dispose() {
    name.dispose();
    displayName.dispose();
    super.dispose();
  }

  Future<void> _copyActionUrl(String url) async {
    var message = 'Enlace de verificación copiado.';
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } catch (_) {
      message = 'No se pudo copiar. Selecciona el texto y vuelve a intentarlo.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openActionUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo abrir el navegador. Copia el enlace y ábrelo manualmente.',
          ),
        ),
      );
    }
  }

  Future<void> submit() async {
    if (saving) return;
    if (!formKey.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
      errorActionUrl = null;
    });
    final created = await widget.create(
      CreateProfileCommand(
        toolKey: toolKey,
        name: name.text,
        displayName: displayName.text,
        setupMode: setupMode,
        seedFromBase: false,
      ),
    );
    if (!mounted) return;
    if (created != null) {
      Navigator.pop(context, created);
      return;
    }
    setState(() {
      saving = false;
      error = widget.readError();
      errorActionUrl = _validHttpsUrl(widget.readActionUrl?.call());
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = profileProvider(toolKey);
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Nuevo perfil'),
        content: SizedBox(
          width: 540,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CreateSteps(),
                const SizedBox(height: 22),
                Text(
                  'Herramienta',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final (index, item)
                        in supportedProfileProviders
                            .where((item) => item.supportsDeviceAuth)
                            .indexed) ...[
                      if (index > 0) const SizedBox(width: 10),
                      Expanded(
                        child: _ToolCard(
                          key: ValueKey('create-tool-${item.toolKey}'),
                          provider: item,
                          selected: item.toolKey == toolKey,
                          onTap: saving
                              ? null
                              : () => setState(() {
                                  toolKey = item.toolKey;
                                  error = null;
                                  errorActionUrl = null;
                                }),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: name,
                        enabled: !saving,
                        textInputAction: TextInputAction.next,
                        autofocus: true,
                        onChanged: (value) {
                          if (customDisplayName) return;
                          final id = value.trim();
                          displayName.text = id.isEmpty
                              ? ''
                              : id[0].toUpperCase() + id.substring(1);
                        },
                        decoration: InputDecoration(
                          labelText: 'Identificador del perfil *',
                          hintText: 'trabajo',
                          prefixText: provider.commandPrefix,
                          helperText:
                              'Será su comando. Letras, números, guion o guion bajo.',
                        ),
                        validator: _validateProfileName,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: displayName,
                        enabled: !saving,
                        onChanged: (value) =>
                            customDisplayName = value.trim().isNotEmpty,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => submit(),
                        decoration: const InputDecoration(
                          labelText: 'Nombre en Nini Hub (opcional)',
                          hintText: 'Cuenta de trabajo',
                          helperText: 'Puedes cambiarlo después.',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'Configuración del perfil',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                RadioGroup<ProfileSetupMode>(
                  groupValue: setupMode,
                  onChanged: saving
                      ? (_) {}
                      : (value) {
                          if (value != null) setState(() => setupMode = value);
                        },
                  child: const Column(
                    children: [
                      RadioListTile<ProfileSetupMode>(
                        value: ProfileSetupMode.shared,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: Text('Usar mis ajustes habituales'),
                        subtitle: Text(
                          'Comparte reglas y skills. La cuenta y el historial quedan separados.',
                        ),
                      ),
                      RadioListTile<ProfileSetupMode>(
                        value: ProfileSetupMode.full,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: Text('Empezar con ajustes nuevos'),
                        subtitle: Text(
                          'Perfil independiente, sin nada de lo anterior.',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    border: Border(
                      left: BorderSide(
                        width: 3,
                        color: provider.supportsDeviceAuth
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        provider.supportsDeviceAuth
                            ? Icons.phonelink_lock_outlined
                            : Icons.login,
                        size: 19,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              provider.supportsDeviceAuth
                                  ? 'Siguiente paso: vincular tu cuenta'
                                  : 'Acceso de ${provider.productName}',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              !provider.supportsDeviceAuth
                                  ? 'La vinculación automática todavía no está disponible para ${provider.productName}. Después de crear el perfil, ábrelo y completa el acceso desde ${provider.productName}.'
                                  : provider.supportsAuthMethodChoice
                                  ? 'Elige navegador o código de dispositivo. La cuenta se guardará solo al confirmar el acceso.'
                                  : provider.toolKey == 'agy-cli'
                                  ? 'Abre el enlace oficial en el navegador que prefieras y pega el código de vuelta. La cuenta se guardará solo al confirmar el acceso.'
                                  : 'Se abrirá la página oficial de ${provider.productName} en tu navegador. La cuenta se guardará solo al confirmar el acceso.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  _CreateErrorCard(
                    message: error!,
                    actionUrl: errorActionUrl,
                    onCopyUrl: errorActionUrl == null
                        ? null
                        : () => unawaited(_copyActionUrl(errorActionUrl!)),
                    onOpenUrl: errorActionUrl == null
                        ? null
                        : () => unawaited(_openActionUrl(errorActionUrl!)),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: saving ? null : submit,
            icon: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add, size: 18),
            label: Text(
              provider.supportsDeviceAuth
                  ? 'Crear y vincular'
                  : 'Crear en ${provider.displayName}',
            ),
          ),
        ],
      ),
    );
  }
}

/// Where the user is in the process: this dialog covers only the first step.
class _CreateSteps extends StatelessWidget {
  const _CreateSteps();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        for (final (index, label) in const [
          'Configura',
          'Vincula',
          'Cuenta creada',
        ].indexed) ...[
          if (index > 0)
            Expanded(
              child: Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                color: colors.outline,
              ),
            ),
          CircleAvatar(
            radius: 11,
            backgroundColor: index == 0
                ? colors.primary
                : colors.surfaceContainerHighest,
            child: Text(
              '${index + 1}',
              textScaler: TextScaler.noScaling,
              style: theme.textTheme.labelSmall?.copyWith(
                color: index == 0 ? colors.onPrimary : colors.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: index == 0 ? colors.onSurface : colors.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.provider,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final ProfileProvider provider;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: .1)
            : colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? colors.primary : colors.outline,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child: Column(
              children: [
                ProfileProviderIcon(toolKey: provider.toolKey, size: 30),
                const SizedBox(height: 9),
                Text(
                  provider.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  provider.productName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RenameProfileDialog extends StatefulWidget {
  const _RenameProfileDialog({
    required this.controller,
    required this.readState,
    required this.profileId,
    required this.toolKey,
    required this.profileName,
  });

  final ProfilesController controller;
  final ProfilesStateReader readState;
  final String profileId;
  final String toolKey;
  final String profileName;

  @override
  State<_RenameProfileDialog> createState() => _RenameProfileDialogState();
}

class _RenameProfileDialogState extends State<_RenameProfileDialog> {
  late final TextEditingController name = TextEditingController(
    text: widget.profileName,
  );
  bool saving = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  bool get _unchanged => name.text.trim() == widget.profileName;

  Future<void> submit() async {
    if (saving || _unchanged) return;
    final invalid = _validateProfileName(name.text.trim());
    if (invalid != null) {
      setState(() => error = invalid);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    final renamed = await widget.controller.rename(
      RenameProfileCommand(profileId: widget.profileId, name: name.text),
    );
    if (!mounted) return;
    if (renamed != null) {
      Navigator.pop(context, renamed);
      return;
    }
    setState(() {
      saving = false;
      error =
          widget.readState().errorMessage ??
          'Ya hay una operación de perfiles en curso.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = profileProvider(widget.toolKey);
    return PopScope(canPop: !saving, child: _dialog(context, provider));
  }

  Widget _dialog(BuildContext context, ProfileProvider provider) {
    return AlertDialog(
      title: const Text('Cambiar identificador'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              enabled: !saving,
              decoration: InputDecoration(prefixText: provider.commandPrefix),
              // Rebuilds to enable "Renombrar" only once the name differs.
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => submit(),
            ),
            const SizedBox(height: 12),
            Text(
              'Nini Hub cambiará el identificador y el comando del perfil. La credencial '
              'local no se modifica, por lo que la cuenta vinculada conserva su acceso.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: saving || _unchanged ? null : submit,
          icon: saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.drive_file_rename_outline, size: 17),
          label: Text(saving ? 'Renombrando…' : 'Renombrar'),
        ),
      ],
    );
  }
}

String? _validateProfileName(String? value) {
  try {
    ProfileName(value ?? '');
    return null;
  } on InvalidProfileNameFailure {
    return 'Usa entre 1 y 48 caracteres: letras, números, guion o guion bajo.';
  }
}

String? _validHttpsUrl(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'https' ? value : null;
}

class _CreateErrorCard extends StatelessWidget {
  const _CreateErrorCard({
    required this.message,
    this.actionUrl,
    this.onCopyUrl,
    this.onOpenUrl,
  });

  final String message;
  final String? actionUrl;
  final VoidCallback? onCopyUrl;
  final VoidCallback? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: .55),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline,
                size: 18,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ],
          ),
          if (actionUrl != null) ...[
            const SizedBox(height: 10),
            Text('Enlace de verificación', style: theme.textTheme.labelMedium),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 68),
                      child: SingleChildScrollView(
                        primary: false,
                        child: SelectableText(
                          actionUrl!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copiar enlace de verificación',
                    onPressed: onCopyUrl,
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: onCopyUrl,
                  icon: const Icon(Icons.copy, size: 17),
                  label: const Text('Copiar enlace'),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenUrl,
                  icon: const Icon(Icons.open_in_new, size: 17),
                  label: const Text('Abrir navegador'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
