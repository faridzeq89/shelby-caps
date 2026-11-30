import 'package:flutter/material.dart';

import '../../services/cloud_backup_service.dart';

/// Este equipo y la cuenta cambiaron por separado (se trabajó en otro equipo y
/// aquí también hay algo sin subir). No se pueden juntar dos bases: el dueño
/// elige cuál vale. **La otra no se pierde**: se guarda con fecha en el
/// historial de la cuenta antes de reemplazarla.
Future<void> resolveSyncConflict(
    BuildContext context, CloudBackupService backup) async {
  final choice = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Hay cambios en dos equipos'),
      content: const SingleChildScrollView(
        child: Text(
          'Se trabajó en otro equipo y este también tiene cambios sin subir. '
          '¿Cuáles quieres usar?\n\n'
          '• Los de este equipo: suben y reemplazan los de la cuenta.\n'
          '• Los de mi otro equipo: bajan y reemplazan los de este.\n\n'
          'Los que no elijas no se borran: quedan guardados con fecha en el '
          'historial de tu cuenta.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'cloud'),
          child: const Text('Los de mi otro equipo'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, 'local'),
          child: const Text('Los de este equipo'),
        ),
      ],
    ),
  );
  if (choice == null) return;
  try {
    if (choice == 'cloud') {
      await backup.useCloudData(); // reinicia/recarga con la base bajada
    } else {
      await backup.keepThisDevice(); // en web recarga
    }
    backup.pendingConflict = false;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo, intenta de nuevo: $e')));
    }
  }
}
