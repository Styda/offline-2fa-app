import 'package:material_ui/material_ui.dart';

import '../state/app_controller.dart';
import 'dialogs.dart';

Future<void> showChangePasswordDialog(
  BuildContext context,
  AppController controller, {
  required bool upgrade,
}) async {
  final t = controller.text;
  final password = await showPasswordDialog(
    context,
    title: upgrade ? t['quickUnlockUpgradeAction'] : t['changeMasterPassword'],
    description: upgrade ? t['quickUnlockUpgradePrompt'] : null,
    label: t['newPassword'],
    confirmLabel: t['confirmNewPassword'],
    emptyError: t['passwordRequired'],
    mismatchError: t['passwordMismatch'],
    cancelLabel: t['cancel'],
    okLabel: t['ok'],
  );
  if (password == null || !context.mounted) {
    return;
  }
  try {
    await controller.changeMasterPassword(password);
  } catch (_) {
    if (context.mounted) {
      await showMessageDialog(
        context,
        title: controller.text['saveFailed'],
        message: controller.text['saveFailed'],
      );
    }
  }
}
