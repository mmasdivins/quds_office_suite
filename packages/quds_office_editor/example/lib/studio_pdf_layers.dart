import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

typedef _Translate = String Function(String, String, String);
typedef _LayerRow = ({PdfLayerOrderEntry entry, int depth});

Future<void> showStudioPdfLayers(
  BuildContext context, {
  required PdfViewerController controller,
  required String Function(String, String, String) t,
}) {
  final source = controller.file;
  if (source == null || source.layers.isEmpty) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (_) =>
        _PdfLayersDialog(controller: controller, source: source, t: t),
  );
}

class _PdfLayersDialog extends StatefulWidget {
  const _PdfLayersDialog({
    required this.controller,
    required this.source,
    required this.t,
  });

  final PdfViewerController controller;
  final PdfFile source;
  final _Translate t;

  @override
  State<_PdfLayersDialog> createState() => _PdfLayersDialogState();
}

class _PdfLayersDialogState extends State<_PdfLayersDialog> {
  final _collapsed = <PdfLayerOrderEntry>{};
  var _query = '';

  List<_LayerRow> _visibleRows(
    List<PdfLayerOrderEntry> roots,
    Map<int, String> labels,
  ) {
    final result = <_LayerRow>[];
    bool include(PdfLayerOrderEntry entry, int depth, bool parentMatches) {
      final label = labels[entry.objectId] ?? entry.label;
      final matches = parentMatches || OfficeFind.contains(label, _query);
      final insertion = result.length;
      var hasMatchingChild = false;
      if (_query.isNotEmpty || !_collapsed.contains(entry)) {
        for (final child in entry.children) {
          hasMatchingChild =
              include(child, depth + 1, matches) || hasMatchingChild;
        }
      }
      if (!matches && !hasMatchingChild) return false;
      result.insert(insertion, (entry: entry, depth: depth));
      return true;
    }

    for (final entry in roots) {
      include(entry, 0, false);
    }
    return result;
  }

  Widget? _disclosure(PdfLayerOrderEntry entry) {
    if (entry.children.isEmpty || _query.isNotEmpty) return null;
    final collapsed = _collapsed.contains(entry);
    final t = widget.t;
    return IconButton(
      tooltip: collapsed
          ? t('Expand layers', 'Ebenen aufklappen', 'توسيع الطبقات')
          : t('Collapse layers', 'Ebenen zuklappen', 'طي الطبقات'),
      icon: Icon(collapsed ? Icons.chevron_right : Icons.expand_more),
      onPressed: () => setState(() {
        if (!_collapsed.remove(entry)) _collapsed.add(entry);
      }),
    );
  }

  Widget _row(
    _LayerRow row,
    Map<int, PdfLayer> layers,
    Map<int, String> labels,
  ) {
    final entry = row.entry;
    final objectId = entry.objectId;
    final layer = layers[objectId];
    final indent = (row.depth * 16.0).clamp(0, 112).toDouble();
    final padding = EdgeInsetsDirectional.only(start: indent, end: 4);
    final disclosure = _disclosure(entry);
    if (layer == null || objectId == null) {
      return ListTile(
        key: ObjectKey(entry),
        dense: true,
        contentPadding: padding,
        leading: disclosure,
        title: Text(entry.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      );
    }
    final t = widget.t;
    final canChange = widget.source.canSetLayerVisible(
      objectId,
      !layer.visible,
    );
    final status = switch (layer) {
      PdfLayer(locked: true) => t('Locked', 'Gesperrt', 'مقفلة'),
      PdfLayer(matchesIntent: false) => t(
        'Inactive in this configuration',
        'In dieser Konfiguration inaktiv',
        'غير نشطة في هذا التكوين',
      ),
      _ when !canChange => t(
        'Conflicts with a locked layer',
        'Konflikt mit einer gesperrten Ebene',
        'تتعارض مع طبقة مقفلة',
      ),
      _ => null,
    };
    return Padding(
      key: ObjectKey(entry),
      padding: padding,
      child: Row(
        children: [
          ?disclosure,
          Expanded(
            child: CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                labels[objectId] ?? layer.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: status == null ? null : Text(status),
              value: layer.visible,
              onChanged: canChange
                  ? (value) {
                      if (identical(widget.controller.file, widget.source)) {
                        widget.controller.setLayerVisible(
                          objectId,
                          value == true,
                        );
                      }
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final t = widget.t;
      final source = widget.source;
      final active = identical(widget.controller.file, source);
      final layers = active ? source.layers : const <PdfLayer>[];
      final configurations = active
          ? source.layerConfigurations
          : const <PdfLayerConfiguration>[];
      final locale = MaterialLocalizations.of(context);
      final byId = <int, PdfLayer>{};
      final totals = <String, int>{};
      final occurrences = <String, int>{};
      final labels = <int, String>{};
      for (final layer in layers) {
        totals.update(layer.name, (count) => count + 1, ifAbsent: () => 1);
      }
      for (final layer in layers) {
        final objectId = layer.objectId;
        if (objectId == null) continue;
        final n = occurrences.update(
          layer.name,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
        byId[objectId] = layer;
        labels[objectId] = totals[layer.name] == 1
            ? layer.name
            : '${layer.name} (${locale.formatDecimal(n)})';
      }
      final roots = active ? source.layerOrder : const <PdfLayerOrderEntry>[];
      final rows = _visibleRows(roots, labels);
      final showSearch =
          layers.length > 4 || roots.any((entry) => entry.children.isNotEmpty);
      final configLabels = <String>[
        for (final (index, config) in configurations.indexed)
          if (config.name.trim().isNotEmpty)
            config.name
          else if (index == 0)
            t(
              'Document default',
              'Dokumentstandard',
              'الإعداد الافتراضي للمستند',
            )
          else
            t('Configuration $index', 'Konfiguration $index', 'التكوين $index'),
      ];
      return AlertDialog(
        title: Text(t('Layers', 'Ebenen', 'الطبقات')),
        content: SizedBox(
          width: 420,
          height: 350,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (configurations.length > 1)
                DropdownButton<int>(
                  key: const ValueKey('pdf-layer-configurations'),
                  isExpanded: true,
                  value: source.activeLayerConfiguration,
                  onChanged: (index) {
                    if (index != null &&
                        identical(widget.controller.file, source)) {
                      widget.controller.selectLayerConfiguration(index);
                    }
                  },
                  items: [
                    for (final (index, label) in configLabels.indexed)
                      DropdownMenuItem(
                        value: index,
                        child: Tooltip(
                          message: configurations[index].creator.isEmpty
                              ? label
                              : '$label · ${configurations[index].creator}',
                          child: Text(
                            configLabels.where((item) => item == label).length >
                                    1
                                ? '$label (${locale.formatDecimal(index + 1)})'
                                : label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                  ],
                ),
              if (showSearch)
                TextField(
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search),
                    labelText: t(
                      'Find layers',
                      'Ebenen suchen',
                      'البحث عن الطبقات',
                    ),
                  ),
                  onChanged: (value) => setState(() => _query = value.trim()),
                ),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: Text(
                          _query.isNotEmpty
                              ? t(
                                  'No matching layers',
                                  'Keine passenden Ebenen',
                                  'لا توجد طبقات مطابقة',
                                )
                              : t(
                                  'No layer controls in this configuration',
                                  'Keine Ebenensteuerung in dieser Konfiguration',
                                  'لا توجد عناصر تحكم في الطبقات في هذا التكوين',
                                ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, index) =>
                            _row(rows[index], byId, labels),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed:
                layers.any((layer) => layer.visible != layer.visibleByDefault)
                ? widget.controller.resetLayers
                : null,
            child: Text(
              t(
                'Reset visibility',
                'Sichtbarkeit zurücksetzen',
                'إعادة ضبط الرؤية',
              ),
            ),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(t('Done', 'Fertig', 'تم')),
          ),
        ],
      );
    },
  );
}
