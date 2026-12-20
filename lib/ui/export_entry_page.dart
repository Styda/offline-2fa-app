import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/models.dart';
import '../core/otpauth.dart';
import '../app.dart';

class ExportEntryPage extends StatelessWidget {
  const ExportEntryPage({super.key, required this.entry});

  final TotpEntry entry;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final t = controller.text;
    final uri = OtpAuthFormatter.format(entry);
    final displayName = entry.issuer.trim().isEmpty
        ? entry.accountName
        : '${entry.issuer.trim()} / ${entry.accountName}';
    return Scaffold(
      appBar: AppBar(title: Text(t['exportEntryTitle'])),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                displayName,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(t['exportEntryDescription']),
              const SizedBox(height: 16),
              Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(
                    data: uri,
                    version: QrVersions.auto,
                    size: 240,
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(t['uriLabel'], style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  uri,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.copy),
                label: Text(t['copyUri']),
                onPressed: () => controller.copySensitiveText(
                  uri,
                  copiedStatusKey: 'uriCopied',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
