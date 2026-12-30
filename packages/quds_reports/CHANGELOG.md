# Changelog

All notable changes to `quds_reports` are documented here.

The version matches `quds_office_engine`. A report API addition lands in both
packages together.

## Unreleased

- Data Matrix barcodes, also with GS1 fields, and a watermark behind the page.
- Columns that come from the data (`crossDataSet`, `crossBy`, `crossSortBy`, `crossLeft`,
  `crossWidth`, `crossRepeat`, `Column`).
- Queries that run for each row of a list (`orders.lines`), parameters with an expression (`<Param>`)
  and `ReportSqlBatchConnector`.
- Groups inside of groups (`<GroupHeader level="1">`, `Group.Outer`), and several design pages
  (`<Pages>`, `visibleWhen`, `resetPageNumbers`).
- Reports can inherit from a base report (`ReportInheritance`, `baseResolver`).
- Reports can have scripts that run while they print (`ReportTemplate.script`, `beforePrint` and
  `afterPrint`).
- Tables of a report can take their rows from a SQL query (`ReportSqlConnector`, `loadQueries`).
- Texts and shapes can be fields of the PDF that its reader fills in or ticks (`editable`,
  `checkedWhen`).
- Word documents inside a report (`ReportWordElement`, `setDocument`).
- Lists inside of lists (`<Detail level="1">`, `Parent`), and subreports with the height of their
  content.
- `stretch`, `borderSides`, `hideZeros` and Code 39 barcodes.
- Totals at the bottom of the page (`printAtBottom`).
- Turned texts and barcodes (`rotation`), texts that leave their band (`overhang`), dates in Catalan,
  Spanish, French and German, and the week of the year (`WEEK`, `WEEKYEAR`).
- Tags inside a text (`markup`), rows that print several times (`copies`), values that do not repeat
  (`hideRepeated`), paper on a roll (`endless`), GS1-128 barcodes, double lines and pictures from a
  path (`imageLoader`).
- Rows in columns (`columns`), child bands (`<Child>`) and RTF in Word documents.
- `validate()` also finds wrong properties, elements and variables in the scripts.

## 1.5.0

Same report surface as `quds_office_engine` 1.5.0.

- Prompted and required variables. Multiple detail sections. Crosstabs.
  Subreports stored inside the `.qrep`.
- Rich text runs, including a link that exports to PDF and Word.
- Italic and bold-italic font files. EAN-13 barcodes.
- Excel pictures and sheet headers. Word pictures for barcodes and shapes.
- Images continue on the next page. An oversized chart is scaled to the page.
- The sales order template, in Arabic and English, is the worked example.

## 1.4.0

First release of the report library.

- `.qrep` packages: `layout.xml`, embedded PNG/JPEG images, embedded TrueType
  fonts, shape layers, and design-time `data/sample.json`.
- Bands, groups, expressions (`SUM`, `TAFQEET`, `AMOUNTWORDS`), typed and
  calculated columns, tables, barcodes, QR codes, charts, and shape maps.
- Export to PDF, XLSX, and DOCX through `QudsReportEngine`.
- `PdfSaveOptions`, `SfntFont`, `BrokenLine`, and `ShapedGlyph` are part of
  this import, because export options, font faces, and laid-out lines use them.
- The visual designer is `package:quds_office_editor/quds_reports.dart`.
- `example/fill_qrep.dart` reads a `.qrep`, overrides its variables, feeds
  live data, and exports PDF, XLSX, and DOCX.
