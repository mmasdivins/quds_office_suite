import 'report_template.dart';

/// Answers to choose from when a report asks for its variables.
abstract final class ReportParameters {
  /// Answers of [variable]: its own, or the values that the field has in
  /// [data], sorted. With [ReportVariable.optionsBy], only those of the rows
  /// with the answer in [answers]; an empty answer keeps them all.
  static List<({String value, String label})> optionsOf(
    ReportVariable variable, {
    required List<ReportVariable> variables,
    required Map<String, Object?> data,
    required Map<String, Object?> answers,
  }) {
    final List<({String value, String label})> own = variable.optionItems;
    if (own.isNotEmpty) {
      return own;
    }
    final (String table, String field) = _split(variable.optionsFrom);
    if (field.isEmpty) {
      return own;
    }
    String? byField;
    final Set<String> wanted = <String>{};
    for (final ReportVariable v in variables) {
      if (v.name != variable.optionsBy) {
        continue;
      }
      final (String byTable, String f) = _split(v.optionsFrom);
      if (byTable == table && f.isNotEmpty) {
        byField = f;
        wanted.addAll(switch (answers[v.name]) {
          null || '' => const <String>[],
          final Iterable<Object?> many => many.map((Object? x) => '$x'),
          final Object one => <String>['$one'],
        });
      }
    }
    final List<Object> values = <Object>{
      for (final Map<Object?, Object?> row in _rows(data, table))
        if (byField == null ||
            wanted.isEmpty ||
            wanted.contains('${row[byField]}'))
          if (row[field] case final Object v when '$v'.trim().isNotEmpty) v,
    }.toList()
      ..sort(
        (Object a, Object b) =>
            a is num && b is num ? a.compareTo(b) : '$a'.compareTo('$b'),
      );
    return <({String value, String label})>[
      for (final Object v in values) (value: '$v', label: '$v'),
    ];
  }

  /// Fields of the lists of [data] that can be a
  /// [ReportVariable.optionsFrom], as `lines.family`.
  static List<String> sources(Map<String, Object?> data) {
    final Set<String> out = <String>{};
    void look(Map<Object?, Object?> row, String path) {
      row.forEach((Object? key, Object? value) {
        final String at = path.isEmpty ? '$key' : '$path.$key';
        switch (value) {
          case final Map<Object?, Object?> inner:
            look(inner, at);
          case final List<Object?> rows:
            for (final Object? r in rows.take(20)) {
              if (r is! Map<Object?, Object?>) {
                break;
              }
              r.forEach((Object? k, Object? v) {
                if (v is String || v is num) {
                  out.add('$at.$k');
                }
              });
              look(r, at);
            }
          default:
        }
      });
    }

    look(data, '');
    return out.toList()..sort();
  }

  /// Table and field of a path.
  static (String, String) _split(String path) {
    final int dot = path.lastIndexOf('.');
    return dot <= 0
        ? ('', '')
        : (path.substring(0, dot), path.substring(dot + 1));
  }

  static Iterable<Map<Object?, Object?>> _rows(
    Map<String, Object?> data,
    String table,
  ) {
    Iterable<Object?> at = <Object?>[data];
    for (final String part in table.split('.')) {
      at = <Object?>[
        for (final Object? o in at)
          if (o is Map<Object?, Object?>)
            if (o[part] case final List<Object?> rows) ...rows else o[part],
      ];
    }
    return at.whereType<Map<Object?, Object?>>();
  }
}
