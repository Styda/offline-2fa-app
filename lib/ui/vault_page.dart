import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/totp.dart';
import '../l10n/strings.dart';
import '../state/app_controller.dart';
import '../app.dart';
import 'dialogs.dart';
import 'entry_card.dart';
import 'entry_edit_page.dart';
import 'export_entry_page.dart';
import 'password_actions.dart';
import 'scan_page.dart';
import 'settings_page.dart';

class VaultPage extends StatefulWidget {
  const VaultPage({super.key});

  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> {
  Timer? _ticker;
  DateTime _now = DateTime.now().toUtc();
  bool _biometricDialogScheduled = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }
      setState(() => _now = DateTime.now().toUtc());
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _maybeOfferBiometric(AppController controller) {
    if (_biometricDialogScheduled || !controller.shouldPromptBiometric) {
      return;
    }
    _biometricDialogScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _showBiometricDialog(controller);
    });
  }

  Future<void> _showBiometricDialog(AppController controller) async {
    final t = controller.text;
    final enable = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t['biometricOfferTitle']),
        content: Text(t['biometricOfferBody']),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(t['notNow']),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(t['enable']),
          ),
        ],
      ),
    );
    await controller.markBiometricPromptHandled();
    if (enable == true && mounted) {
      await controller.enableBiometricUnlock();
    }
  }

  Future<void> _copyCode(TotpEntry entry) async {
    final controller = AppScope.read(context);
    try {
      final result = const TotpService().generate(entry, DateTime.now().toUtc());
      await controller.copySensitiveText(result.code, copiedStatusKey: 'codeCopied');
    } catch (_) {
      // Invalid entry data is ignored; the card shows dashes.
    }
  }

  Future<void> _showAddMenu() async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(t['addManually']),
              onTap: () => Navigator.of(ctx).pop('manual'),
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: Text(t['importUri']),
              onTap: () => Navigator.of(ctx).pop('uri'),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: Text(t['scanQr']),
              onTap: () => Navigator.of(ctx).pop('scan'),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: Text(t['importQrImage']),
              onTap: () => Navigator.of(ctx).pop('image'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) {
      return;
    }
    switch (action) {
      case 'manual':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const EntryEditPage()),
        );
      case 'uri':
        await _importUri();
      case 'scan':
        await _scanQr();
      case 'image':
        await _importQrImage();
    }
  }

  Future<void> _importUri() async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final uriController = TextEditingController();
    String? errorText;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(t['importUriTitle']),
          content: TextField(
            controller: uriController,
            maxLines: 3,
            minLines: 2,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: InputDecoration(
              hintText: t['importUriHint'],
              errorText: errorText,
              errorMaxLines: 3,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(t['cancel']),
            ),
            FilledButton(
              onPressed: () {
                final text = uriController.text.trim();
                if (text.isEmpty) {
                  setState(() => errorText = t['uriCannotBeEmpty']);
                  return;
                }
                Navigator.of(ctx).pop(text);
              },
              child: Text(t['ok']),
            ),
          ],
        ),
      ),
    );
    if (value == null || !mounted) {
      return;
    }
    await controller.importOtpAuthUri(value);
  }

  Future<void> _scanQr() async {
    final controller = AppScope.read(context);
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const ScanPage()),
    );
    if (value == null || !mounted) {
      return;
    }
    await controller.importOtpAuthUri(value);
  }

  Future<void> _importQrImage() async {
    final controller = AppScope.read(context);
    final file = await controller.pickQrImageFile();
    if (file == null || !mounted) {
      return;
    }
    await controller.importQrImage(file);
  }

  Future<void> _showEntryActions(TotpEntry entry) async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final isPinned = controller.isEntryPinned(entry.id);
    final subtitle = entry.issuer.trim().isEmpty
        ? entry.accountName
        : '${entry.issuer.trim()} · ${entry.accountName}';
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              dense: true,
            ),
            ListTile(
              leading: Icon(
                isPinned ? Icons.push_pin : Icons.push_pin_outlined,
              ),
              title: Text(isPinned ? t['unpin'] : t['pin']),
              onTap: () => Navigator.of(ctx).pop('pin'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(t['edit']),
              onTap: () => Navigator.of(ctx).pop('edit'),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_outlined),
              title: Text(t['exportEntry']),
              onTap: () => Navigator.of(ctx).pop('export'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
              title: Text(
                t['delete'],
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) {
      return;
    }
    switch (action) {
      case 'pin':
        await controller.togglePinEntry(entry.id);
      case 'edit':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => EntryEditPage(existing: entry)),
        );
      case 'export':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => ExportEntryPage(entry: entry)),
        );
      case 'delete':
        await _deleteEntry(entry);
    }
  }

  Widget _proxyDecorator(
    Widget child,
    int index,
    Animation<double> animation,
  ) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final value = Curves.easeInOut.transform(animation.value);
        return Material(
          type: MaterialType.transparency,
          child: Transform.scale(
            scale: 1.0 + 0.02 * value,
            child: child,
          ),
        );
      },
      child: child,
    );
  }

  Future<void> _deleteEntry(TotpEntry entry) async {
    final controller = AppScope.read(context);
    final t = controller.text;
    final issuerLabel =
        entry.issuer.trim().isEmpty ? t['noIssuer'] : entry.issuer.trim();
    final confirmed = await showConfirmDialog(
      context,
      title: t['delete'],
      message: t.fmt('confirmDeleteEntry', [issuerLabel, entry.accountName]),
      confirmLabel: t['delete'],
      cancelLabel: t['cancel'],
    );
    if (!confirmed) {
      return;
    }
    await controller.deleteEntry(entry.id);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final t = controller.text;
    final pinned = controller.pinnedEntries;
    final unpinned = controller.unpinnedEntries;
    final hasBothSections = pinned.isNotEmpty && unpinned.isNotEmpty;
    _maybeOfferBiometric(controller);
    return Scaffold(
      appBar: AppBar(
        title: Text(t['vaultTitle']),
        actions: [
          IconButton(
            icon: const Icon(Icons.lock_outline),
            tooltip: t['lock'],
            onPressed: controller.busy ? null : () => controller.lock(),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: t['settings'],
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (controller.busy) const LinearProgressIndicator(),
          if (controller.quickUnlockVault) _QuickUnlockBanner(controller: controller),
          Expanded(
            child: controller.entries.isEmpty
                ? _EmptyVault(text: t)
                : CustomScrollView(
                    slivers: [
                      const SliverToBoxAdapter(child: SizedBox(height: 8)),
                      if (pinned.isNotEmpty)
                        SliverReorderableList(
                          key: const ValueKey('pinned_entries'),
                          itemCount: pinned.length,
                          proxyDecorator: _proxyDecorator,
                          onReorderItem: (oldIndex, newIndex) {
                            unawaited(
                              controller.reorderPinnedEntry(
                                oldIndex,
                                newIndex,
                              ),
                            );
                          },
                          itemBuilder: (context, index) {
                            final entry = pinned[index];
                            final canReorder =
                                !controller.busy && pinned.length > 1;
                            return EntryCard(
                              key: ValueKey(entry.id),
                              entry: entry,
                              now: _now,
                              text: t,
                              isPinned: true,
                              reorderIndex: index,
                              canReorder: canReorder,
                              onTap: () => _copyCode(entry),
                              onLongPress: () => _showEntryActions(entry),
                            );
                          },
                        ),
                      if (hasBothSections)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 4,
                            ),
                            child: Divider(
                              height: 1,
                              thickness: 1,
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                        ),
                      if (unpinned.isNotEmpty)
                        SliverReorderableList(
                          key: const ValueKey('unpinned_entries'),
                          itemCount: unpinned.length,
                          proxyDecorator: _proxyDecorator,
                          onReorderItem: (oldIndex, newIndex) {
                            unawaited(
                              controller.reorderUnpinnedEntry(
                                oldIndex,
                                newIndex,
                              ),
                            );
                          },
                          itemBuilder: (context, index) {
                            final entry = unpinned[index];
                            final canReorder =
                                !controller.busy && unpinned.length > 1;
                            return EntryCard(
                              key: ValueKey(entry.id),
                              entry: entry,
                              now: _now,
                              text: t,
                              isPinned: false,
                              reorderIndex: index,
                              canReorder: canReorder,
                              onTap: () => _copyCode(entry),
                              onLongPress: () => _showEntryActions(entry),
                            );
                          },
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 96)),
                    ],
                  ),
          ),
        ],
      ),
      floatingActionButton: Tooltip(
        message: t['addEntry'],
        child: FloatingActionButton(
          onPressed: controller.busy ? null : _showAddMenu,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

class _QuickUnlockBanner extends StatelessWidget {
  const _QuickUnlockBanner({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final t = controller.text;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: scheme.onTertiaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    t['quickUnlockNotice'],
                    style: TextStyle(color: scheme.onTertiaryContainer),
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => showChangePasswordDialog(context, controller, upgrade: true),
                child: Text(t['quickUnlockUpgradeAction']),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyVault extends StatelessWidget {
  const _EmptyVault({required this.text});

  final AppText text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined, size: 64, color: scheme.outline),
            const SizedBox(height: 16),
            Text(
              text['emptyVault'],
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
