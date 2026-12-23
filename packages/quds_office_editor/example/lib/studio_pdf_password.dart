import 'package:flutter/material.dart';

import 'studio_keyboard_dialog.dart';

Future<bool> showStudioPdfPassword(
  BuildContext context, {
  required String name,
  required String Function(String, String, String) t,
  required Future<bool> Function(String) unlock,
}) async =>
    await showStudioKeyboardDialog<bool>(
      context: context,
      builder: (_) => _PdfPasswordDialog(name: name, t: t, unlock: unlock),
    ) ??
    false;

class _PdfPasswordDialog extends StatefulWidget {
  const _PdfPasswordDialog({
    required this.name,
    required this.t,
    required this.unlock,
  });

  final String name;
  final String Function(String, String, String) t;
  final Future<bool> Function(String) unlock;

  @override
  State<_PdfPasswordDialog> createState() => _PdfPasswordDialogState();
}

class _PdfPasswordDialogState extends State<_PdfPasswordDialog> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final password = _password.text;
    _password.clear();
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final unlocked = await widget.unlock(password);
      if (!mounted) return;
      if (unlocked) {
        Navigator.of(context).pop(true);
        return;
      }
      _error = widget.t(
        'Incorrect password.',
        'Das Passwort ist falsch.',
        'كلمة المرور غير صحيحة.',
      );
    } on FormatException catch (error) {
      _error = error.message;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_error != null) _focus.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(t('Unlock PDF', 'PDF entsperren', 'فتح ملف PDF المحمي')),
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 12),
              studioSubmitOnEnter(
                controller: _password,
                submit: _submit,
                child: TextField(
                  key: const ValueKey('pdf-open-password'),
                  controller: _password,
                  focusNode: _focus,
                  autofocus: true,
                  readOnly: _busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: t('Password', 'Passwort', 'كلمة المرور'),
                    errorText: _error,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(t('Cancel', 'Abbrechen', 'إلغاء')),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(t('Unlock', 'Entsperren', 'فتح')),
          ),
        ],
      ),
    );
  }
}
