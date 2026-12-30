/// SQL data sources: a table of the report schema that is filled with the rows
/// of a query. The report holds the query and the name of its connection; the
/// host holds the connection ([ReportSqlConnector]) and its credentials.
library;

import 'report_data.dart';

/// A query that cannot run, or that failed.
class ReportSqlException implements Exception {
  /// ReportSqlException API.
  const ReportSqlException(this.message);

  /// message API.
  final String message;

  @override
  String toString() => message;
}

/// What a [ReportSqlConnector] has to run.
class ReportSqlQuery {
  /// ReportSqlQuery API.
  const ReportSqlQuery({
    required this.sql,
    this.parameters = const <String, Object?>{},
    this.maxRows,
  });

  /// Text of the query, with its parameters as `:name`.
  final String sql;

  /// Values by name: null, [String], [num], [bool] or [DateTime]. Pass them
  /// to the database as bound parameters, never as text of the query.
  final Map<String, Object?> parameters;

  /// Most rows to read; null for the limit of the connector.
  final int? maxRows;
}

/// Rows of a query.
class ReportSqlResult {
  /// ReportSqlResult API.
  const ReportSqlResult({
    required this.columns,
    required this.rows,
    this.truncated = false,
  });

  /// Names and types, in the order of the query.
  final List<({String name, ReportDataType type})> columns;

  /// Values by column name.
  final List<Map<String, Object?>> rows;

  /// Whether there were more rows than the limit.
  final bool truncated;
}

/// Runs the queries of a report against a database.
///
/// The text comes from the report, which users can edit, so an implementation
/// must make sure on its own side that nothing can be written:
/// [ReportSql.check] only gives early feedback.
abstract interface class ReportSqlConnector {
  /// Runs [query]. Throws a [ReportSqlException] that the user understands.
  Future<ReportSqlResult> run(ReportSqlQuery query);
}

/// A connector that takes many queries at once. Queries that run for each row
/// of a list ([ReportDataSchema.parentOf]) differ only in their values, so a
/// server can check the text and connect a single time.
abstract interface class ReportSqlBatchConnector
    implements ReportSqlConnector {
  /// Runs [queries] and gives their results in the same order.
  Future<List<ReportSqlResult>> runAll(List<ReportSqlQuery> queries);
}

/// Rows of a query that runs for each row of a list.
class ReportRowQueryResult {
  /// ReportRowQueryResult API.
  const ReportRowQueryResult({
    required this.all,
    required this.byRow,
    required this.runs,
  });

  /// All rows, one list after the other.
  final ReportSqlResult all;

  /// The rows for each row of the list, in the order of its rows.
  final List<List<Map<String, Object?>>> byRow;

  /// How many times the query ran: once for rows with the same values.
  final int runs;
}

/// Parameters and first checks of the text of a query.
abstract final class ReportSql {
  static final RegExp _token = RegExp(
    // Comments, texts (also q'[…]') and quoted names are skipped whole.
    r'--[^\n]*|/\*[\s\S]*?\*/'
    r"|\b[nN]?[qQ]'(?:\[[\s\S]*?\]'|\([\s\S]*?\)'|\{[\s\S]*?\}'|<[\s\S]*?>'|(\S)[\s\S]*?\1')"
    r"|'(?:[^']|'')*'"
    r'|"[^"]*"'
    r'|:([A-Za-z][A-Za-z0-9_$#]*)'
    r'|([A-Za-z][A-Za-z0-9_$#]*)'
    r'|;',
  );

  static const Set<String> _writes = <String>{
    'insert', 'update', 'delete', 'into', 'create', 'alter', 'drop', //
    'grant', 'revoke', 'lock', 'nextval',
  };

  /// Names of the `:parameters` of [sql], without repeats (their case does
  /// not matter).
  static List<String> parameters(String sql) {
    final Map<String, String> out = <String, String>{};
    for (final RegExpMatch m in _token.allMatches(sql)) {
      if (m.group(2) case final String name) {
        out.putIfAbsent(name.toLowerCase(), () => name);
      }
    }
    return out.values.toList();
  }

  /// Why [sql] is not a single query that only reads, or null.
  static String? check(String sql) {
    var first = true;
    var ended = false;
    for (final RegExpMatch m in _token.allMatches(sql)) {
      final String text = m[0]!;
      if (text.startsWith('--') || text.startsWith('/*')) {
        continue;
      }
      if (ended) {
        return 'Only one query can run';
      }
      if (text == ';') {
        ended = true;
        continue;
      }
      final String? word = m.group(3)?.toLowerCase();
      if (first && word != 'select' && word != 'with') {
        return 'A query starts with SELECT or WITH';
      }
      first = false;
      if (word != null && _writes.contains(word)) {
        return 'Queries can only read data: ${word.toUpperCase()} is not '
            'allowed';
      }
    }
    return first ? 'The query is empty' : null;
  }

  /// [sql] with its parameters filled by [valueOf]. A list becomes one
  /// parameter for each item, so that `IN (:codes)` works; an empty one is
  /// `NULL`, which matches nothing.
  static ReportSqlQuery bind(
    String sql,
    Object? Function(String name) valueOf, {
    int? maxRows,
  }) {
    final Map<String, Object?> values = <String, Object?>{};
    final Set<String> used = <String>{
      for (final String p in parameters(sql)) p.toLowerCase(),
    };
    final Map<String, String> texts = <String, String>{};
    final String bound = sql.replaceAllMapped(_token, (Match m) {
      final String? name = m.group(2);
      if (name == null) {
        return m[0]!;
      }
      return texts.putIfAbsent(name.toLowerCase(), () {
        final Object? value = valueOf(name);
        if (value is! List<Object?>) {
          values[name] = value;
          return ':$name';
        }
        if (value.isEmpty) {
          return 'NULL';
        }
        if (value.length > 1000) {
          throw ReportSqlException(
            'Parameter :$name has more than 1000 values',
          );
        }
        final List<String> names = <String>[];
        var n = 0;
        for (final Object? item in value) {
          String next;
          do {
            next = 'p${++n}_$name';
            next = next.length > 30 ? next.substring(0, 30) : next;
          } while (!used.add(next.toLowerCase()));
          values[next] = item;
          names.add(':$next');
        }
        return names.join(', ');
      });
    });
    return ReportSqlQuery(sql: bound, parameters: values, maxRows: maxRows);
  }
}
