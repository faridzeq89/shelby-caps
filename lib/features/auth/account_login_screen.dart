import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide TableUpdate;

import '../../core/ui_kit.dart';
import '../../services/auth_controller.dart';
import '../../services/cloud_backup_service.dart';
import 'sync_conflict_dialog.dart';

/// Mensaje claro para los errores de Supabase Auth más comunes.
String friendlyAuthError(Object e) {
  final s = e.toString().toLowerCase();
  if (s.contains('invalid login')) return 'Correo o contraseña incorrectos.';
  if (s.contains('already registered') ||
      s.contains('already been registered')) {
    return 'Ese correo ya tiene cuenta. Usa "Entrar".';
  }
  if (s.contains('password') && s.contains('6')) {
    return 'La contraseña debe tener al menos 6 caracteres.';
  }
  if (s.contains('unable to validate email') || s.contains('invalid email')) {
    return 'El correo no es válido.';
  }
  if (s.contains('socket') ||
      s.contains('failed host lookup') ||
      s.contains('clientexception') ||
      s.contains('network')) {
    return 'Sin conexión a internet. Revisa la señal e intenta de nuevo.';
  }
  return 'No se pudo: $e';
}

/// Inicio de sesión con **correo y contraseña** (como en CloudFix). Es la
/// puerta de la app cuando hay nube: la sesión queda guardada en el equipo y
/// no se vuelve a pedir hasta que se cierre. Al entrar, el equipo se pone al
/// día con la cuenta: si es un equipo nuevo, bajan los datos; si este equipo
/// es el que tiene los datos, suben. Nunca se pierde nada (ver
/// [CloudBackupService.syncWithCloud]).
class AccountLoginScreen extends StatefulWidget {
  const AccountLoginScreen({super.key});

  @override
  State<AccountLoginScreen> createState() => _AccountLoginScreenState();
}

class _AccountLoginScreenState extends State<AccountLoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _password2 = TextEditingController();
  bool _crear = false;
  bool _ver = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _password2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final pass = _password.text;
    if (!email.contains('@') || email.length < 5) {
      setState(() => _error = 'Escribe un correo válido');
      return;
    }
    if (pass.length < 6) {
      setState(
          () => _error = 'La contraseña debe tener al menos 6 caracteres');
      return;
    }
    if (_crear && pass != _password2.text) {
      setState(() => _error = 'Las contraseñas no coinciden');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final backup = context.read<CloudBackupService>();
    final auth = context.read<AuthController>();
    final client = Supabase.instance.client;
    try {
      if (_crear) {
        final res = await client.auth.signUp(email: email, password: pass);
        if (res.session == null) {
          setState(() {
            _busy = false;
            _crear = false;
            _error = 'Cuenta creada. Ahora entra con tu correo.';
          });
          return;
        }
      } else {
        await client.auth.signInWithPassword(email: email, password: pass);
      }
      final sync = await backup.syncWithCloud();
      // Bajó los datos de otro equipo, o (web) subió los de este: la app se
      // está reiniciando/recargando con la base correcta.
      if (sync == CloudSync.downloaded) return;
      if (sync == CloudSync.uploaded && backup.reloadsOnUpload) return;
      if (!mounted) return;
      if (sync == CloudSync.conflict) {
        await resolveSyncConflict(context, backup);
        if (!mounted) return;
      }
      await auth.loginAsOwner();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyAuthError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AbsorbPointer(
                absorbing: _busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: BrandLogo(
                          onDark: !BrandLogo.isDark(AppColors.ink),
                          height: 48),
                    ),
                    const SizedBox(height: 24),
                    Text(
                        _crear
                            ? 'Crear la cuenta del negocio'
                            : 'Iniciar sesión',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      _crear
                          ? 'Con este correo y contraseña entrarás a tus datos '
                              'desde cualquier equipo.'
                          : 'Entra con el correo y la contraseña de tu negocio.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(
                        labelText: 'Correo',
                        prefixIcon: Icon(Icons.mail_outline),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      obscureText: !_ver,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) {
                        if (!_crear) _submit();
                      },
                      decoration: InputDecoration(
                        labelText: 'Contraseña',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: _ver ? 'Ocultar' : 'Mostrar',
                          icon: Icon(
                              _ver ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setState(() => _ver = !_ver),
                        ),
                      ),
                    ),
                    if (_crear) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _password2,
                        obscureText: !_ver,
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Repite la contraseña',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!,
                          style: TextStyle(color: theme.colorScheme.error)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _busy ? null : _submit,
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2))
                          : Icon(_crear ? Icons.person_add_alt : Icons.login),
                      label: Text(_busy
                          ? 'Preparando tus datos…'
                          : (_crear ? 'Crear cuenta' : 'Entrar')),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _crear = !_crear;
                                _error = null;
                              }),
                      child: Text(_crear
                          ? 'Ya tengo cuenta: entrar'
                          : 'Primera vez: crear la cuenta del negocio'),
                    ),
                    const SizedBox(height: 16),
                    // Local-first: sin internet al primer inicio, el mostrador
                    // no se puede quedar sin vender.
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => context
                              .read<CloudBackupService>()
                              .usePinFallback(),
                      icon: const Icon(Icons.dialpad, size: 18),
                      label: const Text('Sin internet: entrar con PIN'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
