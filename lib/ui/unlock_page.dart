import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'dialogs.dart';
import 'language_menu.dart';

class UnlockPage extends StatefulWidget {
  const UnlockPage({super.key});

  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> {
  final TextEditingController _passwordController = TextEditingController();
  bool _obscure = true;
  bool _autoPrompted = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _autoUnlockWithBiometric();
    });
  }

  Future<void> _autoUnlockWithBiometric() async {
    if (_autoPrompted) {
      return;
    }
    final controller = AppScope.read(context);
    if (!controller.biometricUnlockReady || controller.busy) {
      return;
    }
    _autoPrompted = true;
    await controller.unlockWithBiometric();
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final controller = AppScope.read(context);
    setState(() => _localError = null);
    await controller.unlockWithPassword(_passwordController.text);
  }

  Future<void> _resetVault() async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final first = await showConfirmDialog(
      context,
      title: t['resetTitle'],
      message: t['confirmResetInitial'],
      confirmLabel: t['confirm'],
      cancelLabel: t['cancel'],
    );
    if (!first || !mounted) {
      return;
    }
    final second = await showConfirmDialog(
      context,
      title: t['resetTitle'],
      message: t['confirmResetFinal'],
      confirmLabel: t['confirm'],
      cancelLabel: t['cancel'],
    );
    if (!second || !mounted) {
      return;
    }
    try {
      await controller.resetVault();
    } catch (_) {
      if (mounted) {
        await showMessageDialog(
          context,
          title: controller.text['resetTitle'],
          message: controller.text['resetFailed'],
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final t = controller.text;
    final theme = Theme.of(context);
    final errorKey = _localError ?? controller.unlockErrorKey;
    final canUseBiometric = controller.biometricUnlockReady;
    return Scaffold(
      appBar: AppBar(
        title: Text(t['appTitle']),
        actions: const [LanguageMenuButton()],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.lock_outline, size: 64, color: theme.colorScheme.primary),
              const SizedBox(height: 16),
              Text(t['unlockTitle'], style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(t['unlockDescription'], style: theme.textTheme.bodyMedium),
              const SizedBox(height: 24),
              TextField(
                controller: _passwordController,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                autofocus: !canUseBiometric,
                decoration: InputDecoration(
                  labelText: t['masterPassword'],
                  errorText: errorKey == null ? null : t[errorKey],
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                onSubmitted: (_) => _unlock(),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: controller.busy ? null : _unlock,
                child: controller.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(t['unlockButton']),
              ),
              if (canUseBiometric) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.fingerprint),
                  label: Text(t['unlockWithBiometric']),
                  onPressed: controller.busy
                      ? null
                      : () async {
                          await controller.unlockWithBiometric();
                        },
                ),
              ],
              const SizedBox(height: 32),
              TextButton(
                onPressed: controller.busy ? null : _resetVault,
                child: Text(t['resetVault']),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
