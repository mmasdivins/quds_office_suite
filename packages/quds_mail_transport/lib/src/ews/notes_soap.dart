part of 'soap.dart';

extension EwsNotesSoap on EwsSoap {
  String getNotesFolder() => _request('GetFolder', (builder) {
    _folderShape(builder);
    builder.element(
      'm:FolderIds',
      nest: () => _folderId(builder, 'notes', distinguished: true),
    );
  });

  String findNoteIds(String folderId, {required int offset, int? limit}) =>
      _request('FindItem', (builder) {
        builder.element(
          'm:ItemShape',
          nest: () => builder.element('t:BaseShape', nest: 'IdOnly'),
        );
        builder.element(
          'm:IndexedPageItemView',
          attributes: {
            'MaxEntriesReturned': '${limit ?? limits.maxPageSize}',
            'Offset': '$offset',
            'BasePoint': 'Beginning',
          },
        );
        builder.element(
          'm:ParentFolderIds',
          nest: () => _folderId(builder, folderId),
        );
      }, attributes: const {'Traversal': 'Shallow'});

  EwsItemIdPage noteIdPage(String xml) => EwsSoap._guard(() {
    final response = _responses(xml, 'FindItem').single!;
    final root = EwsSoap._one(response, 'RootFolder', _messages);
    final last = EwsSoap._parseBoolean(
      root.getAttribute('IncludesLastItemInRange'),
    );
    final nextText = root.getAttribute('IndexedPagingOffset');
    final next = nextText == null ? null : int.tryParse(nextText);
    if (nextText != null && next == null) EwsSoap._invalid();
    final items = <EwsItemId>[];
    for (final item in EwsSoap._one(root, 'Items', _types).childElements) {
      if (item.namespaceUri != _types) EwsSoap._invalid();
      items.add(EwsSoap._id(EwsSoap._one(item, 'ItemId', _types)));
    }
    return EwsItemIdPage(items: items, lastPage: last, nextOffset: next);
  });

  String getNotes(List<String> ids) => _request('GetItem', (builder) {
    builder.element(
      'm:ItemShape',
      nest: () {
        builder.element('t:BaseShape', nest: 'IdOnly');
        builder.element('t:BodyType', nest: 'Text');
        builder.element(
          't:AdditionalProperties',
          nest: () {
            for (final uri in const [
              'item:Subject',
              'item:Body',
              'item:Categories',
              'item:LastModifiedTime',
            ]) {
              builder.element('t:FieldURI', attributes: {'FieldURI': uri});
            }
          },
        );
      },
    );
    builder.element(
      'm:ItemIds',
      nest: () {
        for (final id in ids) {
          _itemId(builder, id);
        }
      },
    );
  });

  List<EwsNote> noteItems(
    String xml, {
    Map<String, String>? changeKeys,
  }) => EwsSoap._guard(() {
    final responses = _responses(xml, 'GetItem', allowMissing: true);
    final budget = _HeaderBudget(limits.maxResponseBytes);
    final notes = <EwsNote>[];
    for (final response in responses) {
      if (response == null) continue;
      final items = EwsSoap._one(response, 'Items', _messages);
      for (final element in items.childElements) {
        if (element.namespaceUri != _types) EwsSoap._invalid();
        final id = EwsSoap._id(EwsSoap._one(element, 'ItemId', _types));
        if (changeKeys != null) changeKeys[id.id] = id.changeKey;
        final subject = EwsSoap._optionalText(element, 'Subject', budget) ?? '';
        final body = EwsSoap._optionalText(element, 'Body', budget) ?? '';
        final modifiedText = EwsSoap._optionalText(
          element,
          'LastModifiedTime',
          budget,
        );
        final categories = <String>[];
        if (EwsSoap._optional(element, 'Categories', _types)
            case final catContainer?) {
          for (final child in catContainer.childElements) {
            if (child.name.local == 'String' && child.namespaceUri == _types) {
              final text = EwsSoap._text(child, budget).trim();
              if (text.isNotEmpty) categories.add(text);
            }
          }
        }
        notes.add((
          id: id.id,
          subject: subject,
          body: body,
          categories: List.unmodifiable(categories),
          lastModified: modifiedText == null
              ? null
              : DateTime.tryParse(modifiedText)?.toUtc(),
        ));
      }
    }
    return notes;
  });

  String createNote(
    String folderId, {
    required String subject,
    required String body,
    List<String> categories = const [],
  }) => _request('CreateItem', (builder) {
    builder.element(
      'm:SavedItemFolderId',
      nest: () => _folderId(builder, folderId),
    );
    builder.element(
      'm:Items',
      nest: () {
        builder.element(
          't:Message',
          nest: () {
            builder.element('t:ItemClass', nest: 'IPM.StickyNote');
            builder.element('t:Subject', nest: subject.trim());
            builder.element(
              't:Body',
              attributes: const {'BodyType': 'Text'},
              nest: body,
            );
            if (categories.isNotEmpty) {
              builder.element(
                't:Categories',
                nest: () {
                  for (final cat in categories) {
                    final trimmed = cat.trim();
                    if (trimmed.isNotEmpty) {
                      builder.element('t:String', nest: trimmed);
                    }
                  }
                },
              );
            }
          },
        );
      },
    );
  }, attributes: const {'MessageDisposition': 'SaveOnly'});

  String? createdNoteId(String xml) => EwsSoap._guard(() {
    final responses = _responses(xml, 'CreateItem');
    if (responses.length != 1) EwsSoap._invalid();
    final items = EwsSoap._one(responses.single!, 'Items', _messages);
    final first = items.childElements.firstOrNull;
    if (first == null) return null;
    return EwsSoap._id(EwsSoap._one(first, 'ItemId', _types)).id;
  });

  String updateNote(
    String id,
    String changeKey, {
    required String subject,
    required String body,
    List<String> categories = const [],
  }) => _request(
    'UpdateItem',
    (builder) {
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
                  builder.element(
                    't:SetItemField',
                    nest: () {
                      builder.element(
                        't:FieldURI',
                        attributes: const {'FieldURI': 'item:Subject'},
                      );
                      builder.element(
                        't:Message',
                        nest: () =>
                            builder.element('t:Subject', nest: subject.trim()),
                      );
                    },
                  );
                  builder.element(
                    't:SetItemField',
                    nest: () {
                      builder.element(
                        't:FieldURI',
                        attributes: const {'FieldURI': 'item:Body'},
                      );
                      builder.element(
                        't:Message',
                        nest: () => builder.element(
                          't:Body',
                          attributes: const {'BodyType': 'Text'},
                          nest: body,
                        ),
                      );
                    },
                  );
                  final cleanCats = [
                    for (final cat in categories)
                      if (cat.trim().isNotEmpty) cat.trim(),
                  ];
                  if (cleanCats.isEmpty) {
                    builder.element(
                      't:DeleteItemField',
                      nest: () => builder.element(
                        't:FieldURI',
                        attributes: const {'FieldURI': 'item:Categories'},
                      ),
                    );
                  } else {
                    builder.element(
                      't:SetItemField',
                      nest: () {
                        builder.element(
                          't:FieldURI',
                          attributes: const {'FieldURI': 'item:Categories'},
                        );
                        builder.element(
                          't:Message',
                          nest: () => builder.element(
                            't:Categories',
                            nest: () {
                              for (final cat in cleanCats) {
                                builder.element('t:String', nest: cat);
                              }
                            },
                          ),
                        );
                      },
                    );
                  }
                },
              );
            },
          );
        },
      );
    },
    attributes: const {
      'ConflictResolution': 'AlwaysOverwrite',
      'MessageDisposition': 'SaveOnly',
    },
  );
}
