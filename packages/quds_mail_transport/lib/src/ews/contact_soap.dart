part of 'soap.dart';

extension EwsContactSoap on EwsSoap {
  void _contactUri(XmlBuilder builder, EwsContactField field) =>
      builder.element(
        field.key == null ? 't:FieldURI' : 't:IndexedFieldURI',
        attributes: {'FieldURI': field.uri, 'FieldIndex': ?field.key},
      );

  void _contactShape(XmlBuilder builder) => builder.element(
    'm:ItemShape',
    nest: () {
      builder.element('t:BaseShape', nest: 'IdOnly');
      builder.element(
        't:AdditionalProperties',
        nest: () {
          for (final field in EwsContactField.values) {
            _contactUri(builder, field);
          }
        },
      );
    },
  );

  /// Writes the values in schema order, with one element per group.
  void _contactValues(XmlBuilder builder, Map<EwsContactField, String> fields) {
    final written = <String>{};
    for (final field in EwsContactField.values) {
      final value = fields[field];
      if (value == null || !written.add(field.element)) continue;
      builder.element(
        't:${field.element}',
        nest: field.key == null
            ? value
            : () {
                for (final member in EwsContactField.values) {
                  if (member.element != field.element) continue;
                  if (fields[member] case final entry?) {
                    builder.element(
                      't:Entry',
                      attributes: {'Key': member.key!},
                      nest: entry,
                    );
                  }
                }
              },
      );
    }
  }

  String findContacts({required int offset}) => _request('FindItem', (builder) {
    _contactShape(builder);
    builder.element(
      'm:IndexedPageItemView',
      attributes: {
        'MaxEntriesReturned': '${limits.maxPageSize}',
        'Offset': '$offset',
        'BasePoint': 'Beginning',
      },
    );
    builder.element(
      'm:ParentFolderIds',
      nest: () {
        _folderId(builder, 'contacts', distinguished: true);
      },
    );
  }, attributes: const {'Traversal': 'Shallow'});

  /// Distribution lists live in the same folder and are skipped.
  ({List<EwsContact> contacts, int? next}) contactPage(String xml) =>
      EwsSoap._guard(() {
        final responses = _responses(xml, 'FindItem');
        if (responses.length != 1) EwsSoap._invalid();
        final root = EwsSoap._one(responses.single!, 'RootFolder', _messages);
        final (last, next) = EwsSoap._page(root);
        final items = EwsSoap._one(root, 'Items', _types);
        return (
          contacts: [
            for (final item in items.childElements)
              if (item.name.local == 'Contact') _contact(item),
          ],
          next: last ? null : next,
        );
      });

  String getContact(String id) => _request('GetItem', (builder) {
    _contactShape(builder);
    builder.element(
      'm:ItemIds',
      nest: () {
        _itemId(builder, id);
      },
    );
  });

  EwsContact? openedContact(String xml) => EwsSoap._guard(() {
    final response = _responses(xml, 'GetItem', allowMissing: true).single;
    if (response == null) return null;
    final items = EwsSoap._one(response, 'Items', _messages).childElements;
    if (items.length != 1) EwsSoap._invalid();
    return _contact(items.single);
  });

  String createContact(Map<EwsContactField, String> fields) =>
      _request('CreateItem', (builder) {
        builder.element(
          'm:SavedItemFolderId',
          nest: () {
            _folderId(builder, 'contacts', distinguished: true);
          },
        );
        builder.element(
          'm:Items',
          nest: () {
            builder.element(
              't:Contact',
              nest: () {
                _contactValues(builder, fields);
              },
            );
          },
        );
      });

  /// A null value removes the property.
  String updateContact(
    String id,
    String changeKey,
    Map<EwsContactField, String?> changes,
  ) => _request('UpdateItem', (builder) {
    builder.element(
      'm:ItemChanges',
      nest: () {
        builder.element(
          't:ItemChange',
          nest: () {
            _itemId(builder, id, changeKey);
            builder.element(
              't:Updates',
              nest: () {
                for (final MapEntry(key: field, :value) in changes.entries) {
                  builder.element(
                    value == null ? 't:DeleteItemField' : 't:SetItemField',
                    nest: () {
                      _contactUri(builder, field);
                      if (value != null) {
                        builder.element(
                          't:Contact',
                          nest: () {
                            _contactValues(builder, {field: value});
                          },
                        );
                      }
                    },
                  );
                }
              },
            );
          },
        );
      },
    );
  }, attributes: const {'ConflictResolution': 'NeverOverwrite'});

  EwsItemId contactMutation(String xml, String action) => EwsSoap._guard(() {
    final responses = _responses(xml, action);
    if (responses.length != 1) EwsSoap._invalid();
    final items = EwsSoap._one(
      responses.single!,
      'Items',
      _messages,
    ).childElements.toList();
    if (items.length != 1 ||
        items.single.name.local != 'Contact' ||
        items.single.namespaceUri != _types) {
      EwsSoap._invalid();
    }
    return EwsSoap._id(EwsSoap._one(items.single, 'ItemId', _types));
  });

  String resolveNames(String query) => _request(
    'ResolveNames',
    (builder) {
      builder.element('m:UnresolvedEntry', nest: query);
    },
    attributes: const {
      'ReturnFullContactData': 'true',
      'SearchScope': 'ActiveDirectory',
    },
  );

  List<EwsContact> resolvedNames(String xml) => EwsSoap._guard(() {
    final response = _responses(xml, 'ResolveNames').single;
    if (response == null) return const [];
    final found = EwsSoap._one(response, 'ResolutionSet', _messages);
    final people = <EwsContact>[];
    for (final resolution in found.childElements) {
      final budget = _HeaderBudget(limits.maxHeaderBytes);
      final mailbox = EwsSoap._one(resolution, 'Mailbox', _types);
      final address = EwsSoap._optionalText(mailbox, 'EmailAddress', budget);
      // An entry without an ordinary address cannot be written to.
      if (address == null || !validEwsAddress(address)) continue;
      final details = EwsSoap._optional(resolution, 'Contact', _types);
      final fields = details == null
          ? <EwsContactField, String>{}
          : _contactFields(details, budget);
      fields.removeWhere((field, _) => field.isEmail);
      fields[EwsContactField.email1] = address;
      final name = EwsSoap._optionalText(mailbox, 'Name', budget);
      if (name != null) fields[EwsContactField.displayName] = name;
      people.add(EwsContact(fields: fields));
    }
    return people;
  });

  EwsContact _contact(XmlElement item) {
    if (item.name.local != 'Contact' || item.namespaceUri != _types) {
      EwsSoap._invalid();
    }
    final id = EwsSoap._id(EwsSoap._one(item, 'ItemId', _types));
    return EwsContact(
      id: id.id,
      revision: id.changeKey,
      fields: _contactFields(item, _HeaderBudget(limits.maxHeaderBytes)),
    );
  }

  Map<EwsContactField, String> _contactFields(
    XmlElement item,
    _HeaderBudget budget,
  ) {
    final result = <EwsContactField, String>{};
    for (final field in EwsContactField.values) {
      if (field.key == null) {
        final value = EwsSoap._optionalText(item, field.element, budget);
        if (value != null) result[field] = value;
        continue;
      }
      final entry = EwsSoap._optional(item, field.element, _types)
          ?.childElements
          .where((entry) => entry.getAttribute('Key') == field.key)
          .firstOrNull;
      if (entry == null) continue;
      final value = EwsSoap._text(entry, budget);
      // Entries copied from the directory can hold an internal address.
      if (!field.isEmail || value.contains('@')) result[field] = value;
    }
    return result;
  }
}
