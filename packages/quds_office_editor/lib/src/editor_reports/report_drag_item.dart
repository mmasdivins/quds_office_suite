import 'package:flutter/foundation.dart';
import 'package:quds_office_engine/quds_reports.dart';

import 'report_designer_controller.dart';

/// Something that can be dragged onto the report: a tool, a band, or data.
@immutable
sealed class ReportDragItem {
  /// ReportDragItem API.
  const ReportDragItem();
}

/// An element of the insert panel.
class ReportDragTool extends ReportDragItem {
  /// ReportDragTool API.
  const ReportDragTool(this.tool);

  /// tool API.
  final ReportDesignTool tool;
}

/// A new band.
class ReportDragBand extends ReportDragItem {
  /// ReportDragBand API.
  const ReportDragBand(this.kind);

  /// kind API.
  final ReportBandKind kind;
}

/// A whole data set, which becomes a table.
class ReportDragTable extends ReportDragItem {
  /// ReportDragTable API.
  const ReportDragTable(this.table);

  /// Data path without `Data.` (`items`).
  final String table;
}

/// A column of a data set.
class ReportDragColumn extends ReportDragItem {
  /// ReportDragColumn API.
  const ReportDragColumn(this.table, this.column);

  /// Data path without `Data.` (`items`).
  final String table;

  /// column API.
  final String column;
}

/// A single value of the data.
class ReportDragField extends ReportDragItem {
  /// ReportDragField API.
  const ReportDragField(this.path);

  /// Data path without `Data.` (`customer.name`).
  final String path;
}

/// A variable of the report.
class ReportDragVariable extends ReportDragItem {
  /// ReportDragVariable API.
  const ReportDragVariable(this.name);

  /// name API.
  final String name;
}
