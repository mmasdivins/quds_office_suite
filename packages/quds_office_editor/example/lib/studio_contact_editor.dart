import 'package:flutter/material.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'studio_keyboard_dialog.dart';
import 'studio_contacts_strings.dart';
import 'studio_mail_recipients.dart';
import 'studio_strings.dart';

/// The fields in the order in which people read them.
const studioContactFields = [
  EwsContactField.givenName,
  EwsContactField.surname,
  EwsContactField.displayName,
  EwsContactField.company,
  EwsContactField.jobTitle,
  EwsContactField.email1,
  EwsContactField.email2,
  EwsContactField.email3,
  EwsContactField.businessPhone,
  EwsContactField.mobilePhone,
  EwsContactField.homePhone,
];

/// The values to store. The display name follows first and last name until
/// someone enters a different one.
Map<EwsContactField, String> studioContactValues(
  EwsContact? original,
  Map<EwsContactField, String> entered,
) {
  final values = EwsContact(fields: entered).fields;
  final names = EwsContact(
    fields: {
      EwsContactField.givenName: ?values[EwsContactField.givenName],
      EwsContactField.surname: ?values[EwsContactField.surname],
    },
  ).label;
  bool same(EwsContactField field) => values[field] == original?[field];
  final renamed =
      !same(EwsContactField.givenName) || !same(EwsContactField.surname);
  final derived =
      values[EwsContactField.displayName] == null ||
      renamed && same(EwsContactField.displayName);
  return {
    ...values,
    if (derived && names.isNotEmpty) EwsContactField.displayName: names,
  };
}

/// Edits one contact. [save] returns a message when it did not succeed, so the
/// entered text stays in place.
class StudioContactEditor extends StatefulWidget {
  const StudioContactEditor({
    super.key,
    required this.strings,
    required this.save,
    this.contact,
  });

  final StudioStrings strings;
  final EwsContact? contact;
  final Future<String?> Function(Map<EwsContactField, String> fields) save;

  @override
  State<StudioContactEditor> createState() => _StudioContactEditorState();
}

class _StudioContactEditorState extends State<StudioContactEditor> {
  late final _controllers = {
    for (final field in studioContactFields)
      field: TextEditingController(text: widget.contact?[field]),
  };
  bool _saving = false;
  bool _checked = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// An address that was already stored is accepted as it is.
  bool _validEmail(EwsContactField field) {
    final text = _controllers[field]!.text.trim();
    return text.isEmpty ||
        text == widget.contact?[field] ||
        StudioMailRecipients.isSupportedAddress(text);
  }

  Future<void> _save() async {
    if (_saving) return;
    final values = studioContactValues(widget.contact, {
      for (final entry in _controllers.entries) entry.key: entry.value.text,
    });
    final valid = studioContactFields
        .where((field) => field.isEmail)
        .every(_validEmail);
    setState(() {
      _checked = true;
      _error = EwsContact(fields: values).label.isEmpty
          ? widget.strings.contactsNameRequired
          : null;
    });
    if (!valid || _error != null) return;
    setState(() => _saving = true);
    final error = await widget.save(values);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(
          widget.contact?.id == null
              ? strings.contactsNew
              : strings.contactsEdit,
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, field) in studioContactFields.indexed)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: studioSubmitOnEnter(
                      controller: _controllers[field]!,
                      submit: _save,
                      child: TextField(
                        key: ValueKey('studio-contact-${field.name}'),
                        controller: _controllers[field],
                        autofocus: index == 0,
                        enabled: !_saving,
                        maxLength: 250,
                        keyboardType: field.isEmail
                            ? TextInputType.emailAddress
                            : field.isPhone
                            ? TextInputType.phone
                            : TextInputType.text,
                        onChanged: (_) {
                          if (_checked) setState(() {});
                        },
                        onSubmitted: (_) => _save(),
                        decoration: InputDecoration(
                          isDense: true,
                          counterText: '',
                          labelText: strings.contactsField(field),
                          errorText:
                              _checked && field.isEmail && !_validEmail(field)
                              ? strings.contactsInvalidEmail
                              : null,
                        ),
                      ),
                    ),
                  ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(strings.contactsCancel),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(strings.contactsSave),
          ),
        ],
      ),
    );
  }
}
