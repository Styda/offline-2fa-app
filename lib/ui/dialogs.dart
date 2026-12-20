import 'package:material_ui/material_ui.dart';

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

Future<void> showMessageDialog(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<String?> showPasswordDialog(
  BuildContext context, {
  required String title,
  String? description,
  required String label,
  String? confirmLabel,
  required String emptyError,
  String? mismatchError,
  required String cancelLabel,
  required String okLabel,
  bool allowEmpty = false,
}) {
  final passwordController = TextEditingController();
  final confirmController = TextEditingController();
  var obscure = true;

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      String? errorText;
      return StatefulBuilder(
        builder: (ctx, setState) {
          void submit() {
            final value = passwordController.text;
            if (!allowEmpty && value.trim().isEmpty) {
              setState(() => errorText = emptyError);
              return;
            }
            if (confirmLabel != null && confirmController.text != value) {
              setState(() => errorText = mismatchError ?? '');
              return;
            }
            Navigator.of(ctx).pop(value);
          }

          return AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (description != null) ...[
                    Text(description),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: passwordController,
                    obscureText: obscure,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: label,
                      errorText: errorText,
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure ? Icons.visibility : Icons.visibility_off,
                        ),
                        onPressed: () => setState(() => obscure = !obscure),
                      ),
                    ),
                  ),
                  if (confirmLabel != null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: confirmController,
                      obscureText: obscure,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(labelText: confirmLabel),
                      onSubmitted: (_) => submit(),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(cancelLabel),
              ),
              FilledButton(
                onPressed: submit,
                child: Text(okLabel),
              ),
            ],
          );
        },
      );
    },
  );
}
