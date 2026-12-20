import 'package:material_ui/material_ui.dart';

import '../core/base32.dart';
import '../core/models.dart';
import '../state/app_controller.dart';
import '../app.dart';
import 'dialogs.dart';

class EntryEditPage extends StatefulWidget {
  const EntryEditPage({super.key, this.existing});

  final TotpEntry? existing;

  @override
  State<EntryEditPage> createState() => _EntryEditPageState();
}

class _EntryEditPageState extends State<EntryEditPage> {
  late final TextEditingController _issuerController;
  late final TextEditingController _accountController;
  late final TextEditingController _secretController;
  int _digits = 6;
  int _period = 30;
  TotpAlgorithm _algorithm = TotpAlgorithm.sha1;
  bool _submitting = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _issuerController = TextEditingController(text: existing?.issuer ?? '');
    _accountController = TextEditingController(text: existing?.accountName ?? '');
    _secretController = TextEditingController(text: existing?.secret ?? '');
    if (existing != null) {
      _digits = existing.digits == 8 ? 8 : 6;
      _period = existing.period == 60 ? 60 : 30;
      _algorithm = existing.algorithm;
    }
  }

  @override
  void dispose() {
    _issuerController.dispose();
    _accountController.dispose();
    _secretController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final account = _accountController.text.trim();
    if (account.isEmpty) {
      await showMessageDialog(
        context,
        title: t['addEntryTitle'],
        message: t['accountRequired'],
      );
      return;
    }

    final TotpEntry entry;
    if (_isEditing) {
      entry = widget.existing!.copyWith(
        issuer: _issuerController.text.trim(),
        accountName: account,
      );
    } else {
      final secret = _secretController.text.trim();
      try {
        Base32.decode(secret);
      } on FormatException {
        await showMessageDialog(
          context,
          title: t['addEntryTitle'],
          message: t['secretInvalid'],
        );
        return;
      }
      entry = TotpEntry(
        issuer: _issuerController.text.trim(),
        accountName: account,
        secret: secret,
        digits: _digits,
        period: _period,
        algorithm: _algorithm,
      );
    }

    setState(() => _submitting = true);
    try {
      final outcome = _isEditing
          ? await controller.updateEntry(entry)
          : await controller.addEntry(entry);
      if (!mounted) {
        return;
      }
      if (outcome == EntryAddOutcome.added) {
        Navigator.of(context).pop();
        return;
      }
      final key = controller.statusKey;
      if (key != null) {
        await showMessageDialog(
          context,
          title: _isEditing ? t['editEntryTitle'] : t['addEntryTitle'],
          message: controller.text.fmt(key, controller.statusArgs),
        );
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
    final editableParams = !_isEditing;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? t['editEntryTitle'] : t['addEntryTitle']),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isEditing) ...[
                Card(
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      t['editEntryHelp'],
                      style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _issuerController,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: t['issuer'],
                  helperText: _isEditing ? null : t['issuerHint'],
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _accountController,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: t['accountName'],
                  helperText: _isEditing ? null : t['accountHint'],
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _secretController,
                readOnly: _isEditing,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: t['secret'],
                  helperText: _isEditing ? null : t['secretHint'],
                  helperMaxLines: 3,
                  enabled: editableParams,
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: _digits,
                decoration: InputDecoration(
                  labelText: t['digits'],
                  helperText: editableParams ? t['digitsHint'] : null,
                  helperMaxLines: 3,
                ),
                items: const [
                  DropdownMenuItem(value: 6, child: Text('6')),
                  DropdownMenuItem(value: 8, child: Text('8')),
                ],
                onChanged: editableParams
                    ? (value) => setState(() => _digits = value ?? 6)
                    : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: _period,
                decoration: InputDecoration(
                  labelText: t['period'],
                  helperText: editableParams ? t['periodHint'] : null,
                  helperMaxLines: 3,
                ),
                items: const [
                  DropdownMenuItem(value: 30, child: Text('30')),
                  DropdownMenuItem(value: 60, child: Text('60')),
                ],
                onChanged: editableParams
                    ? (value) => setState(() => _period = value ?? 30)
                    : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<TotpAlgorithm>(
                initialValue: _algorithm,
                decoration: InputDecoration(
                  labelText: t['algorithm'],
                  helperText: editableParams ? t['algorithmHint'] : null,
                  helperMaxLines: 3,
                ),
                items: const [
                  DropdownMenuItem(value: TotpAlgorithm.sha1, child: Text('SHA1')),
                  DropdownMenuItem(value: TotpAlgorithm.sha256, child: Text('SHA256')),
                  DropdownMenuItem(value: TotpAlgorithm.sha512, child: Text('SHA512')),
                ],
                onChanged: editableParams
                    ? (value) =>
                        setState(() => _algorithm = value ?? TotpAlgorithm.sha1)
                    : null,
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _submitting || controller.busy ? null : _save,
                child: _submitting || controller.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(t['save']),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
