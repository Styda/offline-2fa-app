import 'package:material_ui/material_ui.dart';

import '../state/app_settings.dart';
import '../app.dart';

class LanguageMenuButton extends StatelessWidget {
  const LanguageMenuButton({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final t = controller.text;
    return PopupMenuButton<AppLanguage>(
      icon: const Icon(Icons.language),
      tooltip: t['language'],
      initialValue: controller.settings.language,
      onSelected: (language) => controller.updateLanguage(language),
      itemBuilder: (context) => [
        PopupMenuItem(value: AppLanguage.system, child: Text(t['followSystem'])),
        PopupMenuItem(value: AppLanguage.zh, child: Text(t['chinese'])),
        PopupMenuItem(value: AppLanguage.en, child: Text(t['english'])),
      ],
    );
  }
}
