import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'language_menu.dart';

class CreateVaultPage extends StatefulWidget {
  const CreateVaultPage({super.key});

  @override
  State<CreateVaultPage> createState() => _CreateVaultPageState();
}

class _CreateVaultPageState extends State<CreateVaultPage> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final password = _passwordController.text;
    if (password.trim().isEmpty) {
      setState(() => _error = t['passwordRequired']);
      return;
    }
    if (_confirmController.text != password) {
      setState(() => _error = t['passwordMismatch']);
      return;
    }
    setState(() {
      _error = null;
      _submitting = true;
    });
    try {
      await controller.createVault(password);
    } catch (_) {
      if (mounted) {
        setState(() => _error = controller.text['errorGeneric']);
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final t = controller.text;
    final theme = Theme.of(context);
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
              Icon(Icons.shield_outlined, size: 64, color: theme.colorScheme.primary),
              const SizedBox(height: 16),
              Text(t['createTitle'], style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(t['createDescription'], style: theme.textTheme.bodyMedium),
              const SizedBox(height: 24),
              TextField(
                controller: _passwordController,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: t['masterPassword'],
                  helperText: t['passwordHint'],
                  helperMaxLines: 3,
                  errorText: _error,
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _confirmController,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: t['confirmPassword']),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _submitting || controller.busy ? null : _create,
                child: _submitting || controller.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(t['createButton']),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
