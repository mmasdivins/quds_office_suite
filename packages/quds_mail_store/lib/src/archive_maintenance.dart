part of 'archive_repository.dart';

extension MailArchiveMaintenance on SqliteMailArchive {
  void _maintenancePage(String? afterId, int limit) {
    if (afterId != null) _id(afterId);
    if (limit < 1 || limit > limits.maxPageSize) {
      SqliteMailArchive._fail(MailProblemCode.invalidInput);
    }
  }

  Future<List<QueryRow>> _maintenanceRows(String? afterId, int limit) => _rows(
    'SELECT id,raw_size,length(raw) AS actual,'
    '${_archiveSizeSql(_archiveMetadataColumns)} AS n, '
    '${_archiveSizeSql(_archiveMetadataColumns, bytes: true)} AS bytes '
    'FROM archive_items WHERE id>? ORDER BY id LIMIT ?',
    [afterId ?? '', limit + 1],
  );

  Future<QueryRow> _metadata(String id) async => (await _rows(
    'SELECT $_maintenanceColumns FROM archive_items WHERE id=?',
    [id],
  )).single;

  static const _maintenanceColumns =
      'id,raw_size,envelope,index_data,metadata_hash,archived_at,'
      'sent_at,subject,preview,attachment_count,index_truncated,text_indexed,text_skipped,text_enabled';

  List<String>? _verifiedFields(QueryRow row) {
    try {
      final envelope = row.read<String>('envelope');
      final data = row.read<String>('index_data');
      final hash = SqliteMailArchive._metadataHash(
        envelope,
        data,
        row.read<int>('raw_size'),
        row.read<int>('archived_at'),
        row.read<int>('attachment_count'),
        row.read<int>('index_truncated') != 0,
        row.read<int>('text_indexed'),
        row.read<int>('text_skipped'),
        row.read<int>('text_enabled') != 0,
      );
      if (hash != row.read<String>('metadata_hash')) return null;
      final decoded = jsonDecode(data);
      if (decoded is! List<Object?> ||
          decoded.length != 8 ||
          decoded.any((value) => value is! String)) {
        return null;
      }
      final fields = decoded.cast<String>();
      final header = MailStoreCodec.decodeEnvelope(envelope);
      if (header.sentAt?.toUtc().millisecondsSinceEpoch !=
              row.readNullable<int>('sent_at') ||
          header.subject != row.read<String>('subject') ||
          archiveTextPrefix(fields[5], 240) != row.read<String>('preview')) {
        return null;
      }
      return fields;
    } on Object {
      return null;
    }
  }

  /// Bound all content before SQLite's whole-index tokenization/check commands.
  /// The byte guard includes NUL suffixes and every UTF-8 byte. It permits at
  /// most three bytes per configured UTF-16 code unit; paged hydration below
  /// also applies the exact Dart code-unit limit. No FTS strings enter Dart.
  Future<void> _wholeIndexBudget() async {
    final row = (await _rows(
      'SELECT count(*) AS n, '
      'coalesce(max(${_archiveSizeSql(_archiveIndexColumns)}),0) AS max_units, '
      'coalesce(max(${_archiveSizeSql(_archiveIndexColumns, bytes: true)}),0) AS max_bytes, '
      'coalesce(sum(${_archiveSizeSql(_archiveIndexColumns, bytes: true)}),0) AS total_bytes, '
      'coalesce(max(length(CAST(id AS BLOB))),0) AS id_bytes '
      'FROM archive_fts',
    )).single;
    if (row.read<int>('n') > limits.maxMessages ||
        row.read<int>('max_units') > limits.maxIndexCodeUnits ||
        row.read<int>('max_bytes') > 3 * limits.maxIndexCodeUnits ||
        row.read<int>('total_bytes') > limits.maxArchiveBytes ||
        row.read<int>('id_bytes') > 64) {
      SqliteMailArchive._fail(MailProblemCode.quotaExceeded);
    }
  }

  /// Verification never changes originals or stored projections. The first
  /// page also runs FTS5's whole-index integrity command, which requires a
  /// write-capable SQLite connection even though it leaves content unchanged.
  /// Per-message verification is paged; use nextAfterId to continue.
  Future<MailResult<MailArchiveMaintenancePage>> verifyIntegrity({
    String? afterId,
    int limit = 50,
    MailCancellationToken? cancellation,
  }) => _run(
    MailArchiveOperation.verify,
    (trace) => _db.transaction(() async {
      _maintenancePage(afterId, limit);
      cancellation?.throwIfCancelled();
      if (afterId == null) {
        await _wholeIndexBudget();
        cancellation?.throwIfCancelled();
        await _db.customStatement(
          "INSERT INTO archive_fts(archive_fts) VALUES('integrity-check')",
        );
        cancellation?.throwIfCancelled();
      }
      final candidates = await _maintenanceRows(afterId, limit);
      final rows = candidates.take(limit).toList();
      final issues = <MailArchiveIntegrityIssue>[];
      for (final candidate in rows) {
        cancellation?.throwIfCancelled();
        final id = candidate.read<String>('id');
        void issue(MailArchiveIntegrityCode code) =>
            issues.add(MailArchiveIntegrityIssue(id: id, code: code));
        if (candidate.read<int>('raw_size') > limits.maxMessageBytes ||
            _archiveExceedsSize(candidate, limits.maxMetadataCodeUnits)) {
          issue(MailArchiveIntegrityCode.exceedsReadLimit);
          trace.items++;
          continue;
        }
        if (candidate.read<int>('actual') != candidate.read<int>('raw_size')) {
          issue(MailArchiveIntegrityCode.rawHashMismatch);
        } else {
          final bytes = (await _rows(
            'SELECT raw FROM archive_items WHERE id=?',
            [id],
          )).single.read<Uint8List>('raw');
          if (crypto.sha256.convert(bytes).toString() != id) {
            issue(MailArchiveIntegrityCode.rawHashMismatch);
          }
          trace.bytes += bytes.length;
        }
        final metadata = await _metadata(id);
        if (_archiveRowSize(metadata, _archiveMetadataColumns) >
            limits.maxMetadataCodeUnits) {
          issue(MailArchiveIntegrityCode.exceedsReadLimit);
          trace.items++;
          continue;
        }
        final fields = _verifiedFields(metadata);
        if (fields == null) {
          issue(MailArchiveIntegrityCode.metadataHashMismatch);
        }
        final indexSizes = await _rows(
          'SELECT ${_archiveSizeSql(_archiveIndexColumns)} AS n, '
          '${_archiveSizeSql(_archiveIndexColumns, bytes: true)} AS bytes '
          'FROM archive_fts WHERE id=? LIMIT 2',
          [id],
        );
        if (indexSizes.any(
          (row) => _archiveExceedsSize(row, limits.maxIndexCodeUnits),
        )) {
          issue(MailArchiveIntegrityCode.indexMismatch);
          trace.items++;
          trace.emit(MailArchivePhase.progress);
          await Future<void>.delayed(Duration.zero);
          continue;
        }
        final indexed = await _rows(
          'SELECT subject,sender,recipients_to,recipients_cc,recipients_bcc,'
          'body,attachment_names,attachment_text FROM archive_fts WHERE id=? LIMIT 2',
          [id],
        );
        if (indexed.isEmpty) {
          issue(MailArchiveIntegrityCode.missingIndex);
        } else if (indexed.length != 1 ||
            _archiveRowSize(indexed.single, _archiveIndexColumns) >
                limits.maxIndexCodeUnits ||
            (fields != null && !_sameFields(indexed.single, fields))) {
          issue(MailArchiveIntegrityCode.indexMismatch);
        }
        if ((await _rows(
          'SELECT 1 FROM archive_origins WHERE message=? LIMIT 1',
          [id],
        )).isEmpty) {
          issue(MailArchiveIntegrityCode.missingOrigin);
        }
        trace.items++;
        trace.emit(MailArchivePhase.progress);
        await Future<void>.delayed(Duration.zero);
      }
      cancellation?.throwIfCancelled();
      return MailArchiveMaintenancePage(
        processed: rows.length,
        nextAfterId: rows.isEmpty ? afterId : rows.last.read<String>('id'),
        hasMore: candidates.length > limit,
        issues: issues,
      );
    }),
  );

  /// Replaces one bounded page atomically. Cancellation/failure preserves every
  /// previous index row in that page. Original MIME bytes are never rewritten.
  /// The first page also rebuilds the entire FTS5 posting structure, allowing
  /// recovery when shadow tables are damaged. That SQLite command is whole-index
  /// work; cancellation is checked immediately before and after it.
  /// Without [codec], verified stored projections are reused. A supplied codec
  /// can refresh extraction and attachment policy from the original bytes.
  Future<MailResult<MailArchiveMaintenancePage>> rebuildIndex({
    String? afterId,
    int limit = 50,
    MailCancellationToken? cancellation,
    MailCodec? codec,
    bool? indexAttachmentText,
  }) => _run(
    MailArchiveOperation.rebuild,
    (trace) => _write(() async {
      _maintenancePage(afterId, limit);
      if (indexAttachmentText != null && codec == null) {
        SqliteMailArchive._fail(MailProblemCode.invalidInput);
      }
      final candidates = await _maintenanceRows(afterId, limit);
      final rows = candidates.take(limit).toList();
      final issues = <MailArchiveIntegrityIssue>[];
      if (afterId == null) {
        cancellation?.throwIfCancelled();
        await _wholeIndexBudget();
        cancellation?.throwIfCancelled();
        await _db.customStatement(
          "INSERT INTO archive_fts(archive_fts) VALUES('rebuild')",
        );
        cancellation?.throwIfCancelled();
        await _db.customStatement(
          'DELETE FROM archive_fts WHERE id NOT IN (SELECT id FROM archive_items)',
        );
      }
      for (final candidate in rows) {
        cancellation?.throwIfCancelled();
        final id = candidate.read<String>('id');
        MailArchiveIntegrityCode? issue;
        if (candidate.read<int>('raw_size') > limits.maxMessageBytes ||
            _archiveExceedsSize(candidate, limits.maxMetadataCodeUnits)) {
          issue = MailArchiveIntegrityCode.exceedsReadLimit;
        } else if (candidate.read<int>('actual') !=
            candidate.read<int>('raw_size')) {
          // A damaged size column must never authorize loading a larger BLOB.
          issue = MailArchiveIntegrityCode.rawHashMismatch;
        } else {
          final row = await _metadata(id);
          if (_archiveRowSize(row, _archiveMetadataColumns) >
              limits.maxMetadataCodeUnits) {
            issue = MailArchiveIntegrityCode.exceedsReadLimit;
          } else {
            var fields = _verifiedFields(row);
            if (fields == null) {
              issues.add(
                MailArchiveIntegrityIssue(
                  id: id,
                  code: MailArchiveIntegrityCode.metadataHashMismatch,
                ),
              );
              trace.items++;
              continue;
            }
            final bytes = (await _rows(
              'SELECT raw FROM archive_items WHERE id=?',
              [id],
            )).single.read<Uint8List>('raw');
            if (bytes.length != candidate.read<int>('raw_size') ||
                crypto.sha256.convert(bytes).toString() != id) {
              issue = MailArchiveIntegrityCode.rawHashMismatch;
            } else {
              trace.bytes += bytes.length;
              if (codec != null) {
                final parsed = codec.parse(
                  bytes,
                  budget: MailReadBudget(maxRawBytes: limits.maxMessageBytes),
                  cancellation: cancellation,
                );
                cancellation?.throwIfCancelled();
                final message = parsed.message;
                if (message == null ||
                    message.raw.sha256 != id ||
                    (parsed.status != MailParseStatus.complete &&
                        parsed.status != MailParseStatus.partial)) {
                  SqliteMailArchive._fail(MailProblemCode.invalidInput);
                }
                final enabled =
                    indexAttachmentText ?? row.read<int>('text_enabled') != 0;
                final projection = await _projection(message, enabled);
                cancellation?.throwIfCancelled();
                _projectionSize(projection);
                final hash = SqliteMailArchive._metadataHash(
                  projection.envelope,
                  projection.data,
                  message.raw.length,
                  row.read<int>('archived_at'),
                  projection.attachmentCount,
                  projection.truncated,
                  projection.textIndexed,
                  projection.textSkipped,
                  enabled,
                );
                await _db.customStatement(
                  'UPDATE archive_items SET envelope=?,index_data=?,metadata_hash=?,'
                  'stored_size=?,sent_at=?,subject=?,preview=?,attachment_count=?,index_truncated=?,'
                  'text_indexed=?,text_skipped=?,text_enabled=? WHERE id=?',
                  [
                    projection.envelope,
                    projection.data,
                    hash,
                    _storedSize(message.raw.length, projection),
                    message.envelope.sentAt?.toUtc().millisecondsSinceEpoch,
                    message.envelope.subject,
                    archiveTextPrefix(projection.fields[5], 240),
                    projection.attachmentCount,
                    projection.truncated ? 1 : 0,
                    projection.textIndexed,
                    projection.textSkipped,
                    enabled ? 1 : 0,
                    id,
                  ],
                );
                fields = projection.fields;
              }
              await _index(id, fields);
              await _fault?.call(MailArchiveCheckpoint.afterIndex);
            }
          }
        }
        if (issue != null) {
          issues.add(MailArchiveIntegrityIssue(id: id, code: issue));
        }
        trace.items++;
        trace.emit(MailArchivePhase.progress);
        await Future<void>.delayed(Duration.zero);
      }
      return MailArchiveMaintenancePage(
        processed: rows.length,
        nextAfterId: rows.isEmpty ? afterId : rows.last.read<String>('id'),
        hasMore: candidates.length > limit,
        issues: issues,
      );
    }, cancellation: cancellation),
  );
}

bool _sameFields(QueryRow row, List<String> fields) {
  const columns = [
    'subject',
    'sender',
    'recipients_to',
    'recipients_cc',
    'recipients_bcc',
    'body',
    'attachment_names',
    'attachment_text',
  ];
  for (var i = 0; i < columns.length; i++) {
    final indexed = row.read<String>(columns[i]);
    // Older versions indexed the marks, too.
    if (indexed != fields[i] && indexed != withoutOptionalMarks(fields[i])) {
      return false;
    }
  }
  return true;
}
