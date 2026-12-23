
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/totp.dart';
import '../l10n/strings.dart';

class EntryCard extends StatelessWidget {
  const EntryCard({
    super.key,
    required this.entry,
    required this.now,
    required this.text,
    required this.onTap,
    required this.onLongPress,
    this.isPinned = false,
    this.reorderIndex = 0,
    this.canReorder = false,
  });

  final TotpEntry entry;
  final DateTime now;
  final AppText text;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool isPinned;
  final int reorderIndex;
  final bool canReorder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final issuerLabel = entry.issuer.trim().isEmpty ? text['noIssuer'] : entry.issuer.trim();
    String code;
    int remaining;
    int period = entry.period <= 0 ? 30 : entry.period;
    try {
      final result = const TotpService().generate(entry, now);
      code = result.code;
      remaining = result.remainingSeconds;
    } catch (_) {
      code = '------';
      remaining = 0;
    }
    final progress = period <= 0 ? 0.0 : (remaining / period).clamp(0.0, 1.0);

    Widget dragHandle = ColoredBox(
      color: Colors.transparent,
      child: SizedBox(
        width: 36,
        height: 72,
        child: Center(
          child: Icon(
            Icons.drag_indicator,
            size: 20,
            color: canReorder
                ? theme.colorScheme.onSurfaceVariant.withAlpha(160)
                : theme.colorScheme.onSurfaceVariant.withAlpha(64),
          ),
        ),
      ),
    );
    if (canReorder) {
      dragHandle = ReorderableDragStartListener(
        index: reorderIndex,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: dragHandle,
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          dragHandle,
          Expanded(
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final codeMaxWidth = constraints.maxWidth * 0.58;
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (isPinned) ...[
                                        Icon(
                                          Icons.push_pin,
                                          size: 16,
                                          color: theme.colorScheme.primary,
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Expanded(
                                        child: Text(
                                          issuerLabel,
                                          style: theme.textTheme.titleMedium?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    entry.accountName,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: codeMaxWidth),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  _formatCode(code),
                                  style: theme.textTheme.headlineMedium?.copyWith(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.2,
                                    height: 1.1,
                                    color: theme.colorScheme.primary,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 6,
                              backgroundColor: theme.colorScheme.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          text.fmt('remainingSeconds', [remaining]),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatCode(String code) {
    if (code.length == 8) {
      return '${code.substring(0, 4)} ${code.substring(4)}';
    }
    if (code.length == 6) {
      return '${code.substring(0, 3)} ${code.substring(3)}';
    }
    return code;
  }
}
