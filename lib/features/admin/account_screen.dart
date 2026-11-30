import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide TableUpdate;

import '../../core/ui_kit.dart';
import '../../services/auth_controller.dart';
import '../../services/cloud_backup_service.dart';
import '../auth/account_login_screen.dart' show friendlyAuthError;
import '../auth/sync_conflict_dialog.dart';

/// Cuenta del negocio: inicia sesión con correo y contraseña para **acceder a
/// tus datos desde otro equipo**. No es para trabajar al mismo tiempo en dos
/// lados; es para poder continuar en otra tablet/teléfono. Cada cuenta respalda
/// en su carpeta privada de la nube; al entrar en un equipo vacío, baja solos
/// tus datos.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final CloudBackupService _backup = context.read<CloudBackupService>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;

  SupabaseClient get _auth => Supabase.instance.client;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _signIn({required bool crear}) async {
    final email = _email.text.trim();
    final pass = _password.text;
    if (!email.contains('@') || email.length < 5) {
      _toast('Escribe un correo válido');
      return;
    }
    if (pass.length < 6) {
      _toast('La contraseña debe tener al menos 6 caracteres');
      return;
    }
    setState(() => _busy = true);
    try {
      if (crear) {
        final res = await _auth.auth.signUp(email: email, password: pass);
        if (res.session == null) {
          // Con auto-confirmación esto no debería pasar; por si acaso.
          _toast('Cuenta creada. Ahora inicia sesión.');
          setState(() => _busy = false);
          return;
        }
      } else {
        await _auth.auth.signInWithPassword(email: email, password: pass);
      }
      await _afterSignIn();
    } catch (e) {
      if (mounted) _toast(friendlyAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Tras iniciar sesión, pone el equipo al día con la cuenta.
  Future<void> _afterSignIn() async {
    final outcome = await _backup.syncWithCloud();
    if (!mounted) return;
    switch (outcome) {
      case CloudSync.conflict:
        await resolveSyncConflict(context, _backup);
      case CloudSync.offline:
        _toast('Sin conexión: se pondrá al día cuando haya internet.');
      case CloudSync.uploaded:
        _toast('Listo: tus datos quedaron en tu cuenta.');
      case CloudSync.downloaded:
      case CloudSync.upToDate:
      case CloudSync.notSignedIn:
        break;
    }
    if (mounted) setState(() {});
  }

  Future<void> _uploadNow() async {
    setState(() => _busy = true);
    try {
      await _backup.uploadThisDevice();
      // En web la app se recarga sola tras subir; en nativo seguimos aquí.
      if (mounted) _toast('Datos de este equipo subidos a tu cuenta.');
    } catch (e) {
      if (mounted) _toast('No se pudo subir: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadNow() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Descargar mis datos'),
        content: const Text(
            'Reemplaza los datos de este equipo con los de tu cuenta. Lo que '
            'hay aquí no se borra: queda guardado en el historial. ¿Continuar?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Descargar')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      // Guarda lo de este equipo en el historial y reinicia con lo bajado.
      await _backup.accountDownload();
    } catch (e) {
      if (mounted) {
        final msg = e is StateError ? e.message : 'No se pudo: $e';
        _toast(msg);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    final nueva = TextEditingController();
    final repite = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cambiar contraseña'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nueva,
              obscureText: true,
              decoration:
                  const InputDecoration(labelText: 'Contraseña nueva'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: repite,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Repítela'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Guardar')),
        ],
      ),
    );
    final pass = nueva.text;
    final pass2 = repite.text;
    nueva.dispose();
    repite.dispose();
    if (ok != true) return;
    if (pass.length < 6) {
      _toast('La contraseña debe tener al menos 6 caracteres');
      return;
    }
    if (pass != pass2) {
      _toast('Las contraseñas no coinciden');
      return;
    }
    setState(() => _busy = true);
    try {
      await _backup.changePassword(pass);
      if (mounted) _toast('Contraseña cambiada. Úsala en tus otros equipos.');
    } catch (e) {
      if (mounted) _toast(friendlyAuthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Cerrar sesión de la cuenta'),
        content: const Text(
            'Los datos de este equipo se quedan aquí; solo se desconecta la '
            'cuenta. ¿Continuar?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Cerrar sesión')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _backup.signOutAccount(); // sube antes lo pendiente
    } catch (e) {
      if (mounted) _toast('No se pudo subir antes de salir: $e');
    }
    if (mounted) {
      context.read<AuthController>().logout();
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final signedIn = _backup.isSignedIn;
    return Scaffold(
      appBar: AppBar(title: const Text('Cuenta del negocio')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            WarningBanner(
              icon: Icons.devices_outlined,
              title: signedIn ? 'Cuenta conectada' : 'Accede desde otro equipo',
              message: signedIn
                  ? 'Entra con este mismo correo en otro equipo para continuar '
                      'con tus datos.'
                  : 'Inicia sesión para poder acceder a tus datos desde otro '
                      'equipo. No es para trabajar al mismo tiempo en dos lados.',
            ),
            const SizedBox(height: 16),
            if (signedIn) ..._signedInView(theme) else ..._signInForm(theme),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _signInForm(ThemeData theme) => [
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Correo',
            hintText: 'tucorreo@ejemplo.com',
            prefixIcon: Icon(Icons.mail_outline),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: !_showPassword,
          decoration: InputDecoration(
            labelText: 'Contraseña',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              icon: Icon(
                  _showPassword ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : () => _signIn(crear: false),
            icon: const Icon(Icons.login),
            label: const Text('Iniciar sesión'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : () => _signIn(crear: true),
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Crear cuenta nueva'),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Usa un correo y una contraseña que recuerdes: son la llave para '
          'entrar a tus datos en cualquier equipo.',
          style: theme.textTheme.bodySmall,
        ),
      ];

  List<Widget> _signedInView(ThemeData theme) => [
        SurfaceCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.verified_user_outlined, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_backup.accountEmail ?? 'Cuenta',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                  _backup.hasPendingChanges
                      ? 'Sesión iniciada. Hay cambios de este equipo sin subir.'
                      : 'Sesión iniciada. Este equipo está al día.',
                  style: theme.textTheme.bodySmall),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _uploadNow,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Subir los cambios de este equipo'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _downloadNow,
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('Descargar mis datos ahora'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _changePassword,
            icon: const Icon(Icons.key_outlined),
            label: const Text('Cambiar contraseña'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: TextButton.icon(
            onPressed: _busy ? null : _signOut,
            icon: Icon(Icons.logout, color: theme.colorScheme.error),
            label: Text('Cerrar sesión',
                style: TextStyle(color: theme.colorScheme.error)),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Tus cambios suben solos a tu cuenta (en la versión web, al salir de '
          'la app). En otro equipo, entra con este correo y tus datos bajan '
          'automáticamente. Nunca se borra nada: lo que se reemplaza queda en '
          'el historial.',
          style: theme.textTheme.bodySmall,
        ),
      ];
}
