# quds_reports

<p>
  <a href="https://pub.dev/packages/quds_reports"><img alt="pub package" src="https://img.shields.io/pub/v/quds_reports.svg"/></a>
  <a href="https://pub.dev/packages/quds_reports/score"><img alt="pub points" src="https://img.shields.io/pub/points/quds_reports"/></a>
  <a href="https://pub.dev/packages/quds_reports/score"><img alt="likes" src="https://img.shields.io/pub/likes/quds_reports?label=likes"/></a>
  <a href="https://github.com/MohammedAsaadAsaad/quds_office_suite/blob/main/LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-0B1F3A"/></a>
  <img alt="platforms" src="https://img.shields.io/badge/platforms-VM%20·%20web%20·%20Flutter-0175C2"/>
  <img alt="Dart 3" src="https://img.shields.io/badge/Dart-3.12%2B-0175C2?logo=dart&logoColor=white"/>
  <img alt="directions" src="https://img.shields.io/badge/LTR%20·%20RTL%20·%20Arabic-C9A227"/>
</p>

**Band reports for Dart.** Design a `.qrep` once, fill it with variables and
data, and take back paginated **PDF**, **XLSX**, or **DOCX**. Expressions,
grouping, charts, shape maps, barcodes, and Arabic amount-in-words
(`TAFQEET`) are in the file.

Pure Dart. A server, a CLI, and a Flutter app call the same
`QudsReportEngine`. The desktop designer for these files is
[Quds Report Studio](#quds-report-studio).

<table>
  <tr>
    <td width="33%"><img src="example/screenshots/report_sales_performance.png" alt="Sales dashboard with KPI cards and charts"/></td>
    <td width="33%"><img src="example/screenshots/report_sales_invoice_ar.png" alt="Arabic VAT invoice"/></td>
    <td width="33%"><img src="example/screenshots/report_account_statement_ar.png" alt="Arabic account statement"/></td>
  </tr>
  <tr>
    <td>Sales dashboard: KPI cards, vector charts, grouped table</td>
    <td>Arabic RTL invoice: QR code, tafqeet, totals</td>
    <td>Account statement: running balance, area chart</td>
  </tr>
</table>

<table>
  <tr>
    <td width="33%"><img src="example/screenshots/report_certificate_ar.png" alt="Arabic certificate"/></td>
    <td width="33%"><img src="example/screenshots/report_product_catalog_en.png" alt="Product catalog"/></td>
    <td width="33%"><img src="example/screenshots/report_chart_gallery.png" alt="Chart gallery"/></td>
  </tr>
  <tr>
    <td>Certificate with seal and signature saved in the file</td>
    <td>Catalog: photos travel inside the <code>.qrep</code></td>
    <td>Charts drawn as vectors, including extruded columns</td>
  </tr>
</table>

## Install

```yaml
dependencies:
  quds_reports: ^1.5.0
```

```dart
import 'package:quds_reports/quds_reports.dart';
```

The Flutter designer is a second import, in
[`quds_office_editor`](https://pub.dev/packages/quds_office_editor):

```yaml
dependencies:
  quds_office_editor: ^1.5.0
```

```dart
import 'package:quds_office_editor/quds_reports.dart';
```

That import is this library plus `QudsReportDesigner`.

## Quds Report Studio

[Quds Report Studio](https://github.com/MohammedAsaadAsaad/quds_office_suite/tree/main/apps/quds_report_studio)
is the free desktop app for drawing these reports. You design the layout
there, save a `.qrep`, then your Dart program opens that file, passes
variables and data, and exports. The studio ships 20 ready-made templates,
Arabic and English: invoices, statements, vouchers, inventory, catalogs,
certificates, class certificates (one page per student), a sales dashboard,
and a chart gallery with a country shape map.

![Quds Report Studio designing a dashboard](example/screenshots/report_studio_designer.png)

| Platform | Installer | Portable |
| --- | --- | --- |
| Windows 10/11 (x64) | [QudsReportStudio-1.5.0-windows-x64-setup.exe](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/download/studio-v1.5.0/QudsReportStudio-1.5.0-windows-x64-setup.exe) | [QudsReportStudio-1.5.0-windows-x64-portable.zip](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/download/studio-v1.5.0/QudsReportStudio-1.5.0-windows-x64-portable.zip) |
| Debian / Ubuntu (x64) | [quds-report-studio_1.5.0_amd64.deb](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/download/studio-v1.5.0/quds-report-studio_1.5.0_amd64.deb) | [QudsReportStudio-1.5.0-linux-x64.tar.gz](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/download/studio-v1.5.0/QudsReportStudio-1.5.0-linux-x64.tar.gz) |

- **Windows:** run the setup. It doesn't need admin rights unless you
  choose "all users". Uninstall it from *Settings › Apps*.
- **Debian / Ubuntu:** `sudo apt install ./quds-report-studio_1.5.0_amd64.deb`,
  and `sudo apt remove quds-report-studio` to uninstall.
- **Other Linux distributions:** extract the tar.gz and run `./install.sh`
  (per user, no root). Run `~/.local/opt/quds-report-studio/uninstall.sh`
  to remove it.
- **`.qrep` files:** on its first run the studio registers itself as the app
  for `.qrep` files, so double-clicking a report opens it in the studio.

Checksums and every build are on the
[studio 1.5.0 release](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/tag/studio-v1.5.0).

<table>
  <tr>
    <td width="50%"><img src="example/screenshots/report_studio_templates.png" alt="Product catalog open in the studio"/></td>
    <td width="50%"><img src="example/screenshots/studio_templates_menu.png" alt="Templates menu in the studio"/></td>
  </tr>
  <tr>
    <td>A catalog template, photos saved inside the <code>.qrep</code></td>
    <td>The template gallery: Arabic and English families</td>
  </tr>
  <tr>
    <td><img src="example/screenshots/studio_preview.png" alt="Paginated preview"/></td>
    <td><img src="example/screenshots/studio_rtl_invoice.png" alt="Arabic invoice in the designer"/></td>
  </tr>
  <tr>
    <td>Preview: the same pages the PDF export writes</td>
    <td>Arabic invoice on the design canvas</td>
  </tr>
</table>

## Read a `.qrep`, pass variables and data, export

This is the path a server takes. The `.qrep` already holds the layout, the
images, the fonts, and the rows the studio previewed. You override the
variables, replace the data, and export. Preview rows stay in the file for
the next time someone opens it in the studio. Export uses what you pass.

```dart
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_reports/quds_reports.dart';

Future<void> main() async {
  final QudsReportEngine engine = QudsReportEngine.fromPackage(
    File('invoice.qrep').readAsBytesSync(),
    variables: <String, Object?>{
      'company': 'Northwind Traders',
      'vatRate': 0.15,
    },
  );

  // Live data. Names match <Field>, <Table>, and {{Data.*}} in the file.
  engine.data
    ..set('customer', 'Contoso Ltd')
    ..set('invoiceNo', 'INV-2026-014')
    ..setTable('items', <Map<String, Object?>>[
      <String, Object?>{'name': 'Laptop 14"', 'qty': 2, 'price': 1250},
      <String, Object?>{'name': 'Monitor 27" 4K', 'qty': 3, 'price': 410},
      <String, Object?>{'name': 'Docking station', 'qty': 2, 'price': 189.5},
    ]);

  // The map wins over engine.data on the same key. An empty map keeps it.
  final Uint8List pdf = await engine.exportToPdf(const <String, Object?>{});
  final Uint8List xlsx = engine.exportToExcelSync(const <String, Object?>{});
  final Uint8List docx = engine.exportToWordSync(const <String, Object?>{});

  File('invoice.pdf').writeAsBytesSync(pdf);
  File('invoice.xlsx').writeAsBytesSync(xlsx);
  File('invoice.docx').writeAsBytesSync(docx);
}
```

`variables:` replaces `<Var>` values from the file (`Variables.company`,
`Variables.vatRate`). `engine.data` fills `Data.customer`, `Data.invoiceNo`,
and the `items` table. A calculated column such as `line = qty * price`
is filled before totals and `{{item.line}}` run.

A runnable copy writes a small `.qrep`, reads it back, and exports all
three formats:

```bash
dart run example/fill_qrep.dart
```

[`example/fill_qrep.dart`](example/fill_qrep.dart).

`engine.validate()` lists expression errors before you export. `strict: true`
on the engine throws instead of printing `#ERR`.

### The same report, three files

<table>
  <tr>
    <td width="33%"><img src="example/screenshots/report_sales_performance.png" alt="Dashboard as PDF"/></td>
    <td width="33%"><img src="example/screenshots/report_sales_performance_xlsx.png" alt="Dashboard as Excel"/></td>
    <td width="33%"><img src="example/screenshots/report_inventory_ar.png" alt="Arabic inventory"/></td>
  </tr>
  <tr>
    <td>PDF, paginated by the engine</td>
    <td>XLSX with native Excel charts</td>
    <td>Arabic inventory: pie, bars, groups</td>
  </tr>
</table>

## What you can put in a report

<table>
  <tr>
    <td width="50%"><img src="example/screenshots/report_invoice_en.png" alt="English invoice with a barcode"/></td>
    <td width="50%"><img src="example/screenshots/report_receipt_voucher_ar.png" alt="Arabic receipt voucher"/></td>
  </tr>
  <tr>
    <td>English invoice with a Code 128 barcode</td>
    <td>Arabic receipt voucher</td>
  </tr>
  <tr>
    <td><img src="example/screenshots/report_chart_extruded.png" alt="Extruded charts"/></td>
    <td><img src="example/screenshots/report_shape_map.png" alt="Country shape map"/></td>
  </tr>
  <tr>
    <td>Extruded columns, pies, and donuts</td>
    <td>Shape map colored from a table, with labels</td>
  </tr>
</table>

| Piece | What it does |
| --- | --- |
| **Bands** | Report header, page header, group header, detail, group footer, page footer, report summary |
| **Detail** | One row per record, or one whole page per record (class certificates, mail-merge style) |
| **Lists inside of lists** | Orders, their lines and the lots of each line, over any number of levels |
| **Groups inside of groups** | Countries, their customers and their invoices, with totals for each |
| **Design pages** | Several pages in one report, each with its size, orientation and bands |
| **Subreports** | A small report inside of a band, with its own bands |
| **Elements** | Text, image, table, barcode, QR, shape, chart, shape map |
| **Charts** | Column, bar, line, area, pie, donut, stacked, combo, waterfall, gauge, bullet, funnel, scatter, bubble, radar, heatmap, sparkline, extruded |
| **Expressions** | `{{Data.customer}}`, `{{item.qty * item.price \| n2}}`, `SUM`, `TAFQEET` |
| **Variables** | Typed values the host overrides per export: company name, tax rate, labels |
| **Data** | Fields, tables, typed columns, calculated columns (`qty * price`) |
| **Package** | Images, TrueType fonts, and shape layers saved inside the `.qrep` |
| **Directions** | LTR and RTL. Arabic templates mirror the X axis |

## Inside the studio

<table>
  <tr>
    <td width="50%"><img src="example/screenshots/studio_chart.png" alt="Chart selected in the inspector"/></td>
    <td width="50%"><img src="example/screenshots/studio_data_explorer.png" alt="Data explorer"/></td>
  </tr>
  <tr>
    <td>Chart inspector: type, series, and plot</td>
    <td>Data explorer: tables, types, calculated columns</td>
  </tr>
  <tr>
    <td><img src="example/screenshots/studio_variables.png" alt="Variables page"/></td>
    <td><img src="example/screenshots/studio_fonts.png" alt="Embedded fonts"/></td>
  </tr>
  <tr>
    <td>Variables the host will override at export</td>
    <td>Fonts embedded in the <code>.qrep</code></td>
  </tr>
  <tr>
    <td><img src="example/screenshots/studio_autocomplete.png" alt="Expression suggestions"/></td>
    <td><img src="example/screenshots/studio_dark.png" alt="Dark studio"/></td>
  </tr>
  <tr>
    <td><code>{{ }}</code> suggestions from the sample data</td>
    <td>Dark chrome. The page stays white, like paper</td>
  </tr>
  <tr>
    <td><img src="example/screenshots/studio_arabic_ui.png" alt="Arabic studio UI"/></td>
    <td><img src="example/screenshots/report_certificate_ar.png" alt="Arabic certificate PDF"/></td>
  </tr>
  <tr>
    <td>The studio itself in Arabic</td>
    <td>The certificate that file exports to</td>
  </tr>
</table>

Embed the same designer in your own Flutter app:

```dart
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_editor/quds_reports.dart';

final ReportDesignerController controller = ReportDesignerController.fromPackage(
  File('invoice.qrep').readAsBytesSync(),
);

QudsReportDesigner(
  controller: controller,
  onExport: (ReportExportFormat format, Uint8List bytes) {
    // format.name is pdf, xlsx, or docx
  },
);
```

The **Structure** panel shows the bands and elements of the report as a tree. A click selects one on the
canvas, and a search finds one by its name or text.

Fields, tables, variables and bands are dragged from the **Fields** panel onto the report, and tools
from the insert panel. Drag the caption of a detail or group band to move it.

`ReportTemplateLibrary.bundled()` loads the 22 templates that ship with the
editor. Download the studio from the links above if you want the designer
without embedding it.

## The `.qrep` file

```text
invoice.qrep
├── mimetype            application/vnd.quds.qrep+zip
├── layout.xml          <QudsReport> bands, variables, schema
├── data/sample.json    rows the studio previews with
├── images/logo.png     <Image source="logo"/>
├── fonts/Amiri/regular.ttf
├── fonts/Amiri/bold.ttf
├── shapes/districts.qmap
├── base/base.json      only when it inherits: name of the base report
└── base/layout.xml     and its layout when this one was saved
```

```dart
final ReportPackage package = ReportPackage.decode(File('invoice.qrep').readAsBytesSync());
final QudsReportEngine engine = QudsReportEngine.fromPackage(
  File('invoice.qrep').readAsBytesSync(),
  variables: <String, Object?>{'vatRate': 0.15},
);
```

Images are PNG or JPEG. Fonts are single glyf `.ttf` files. Each entry is
limited to 64 MB. `fromPackage` registers the embedded fonts beside any
`fonts:` you pass, and your families win when a name appears in both. An
older plain-XML `.qrep` still opens.

Build one in code when you have no studio file yet:

```dart
final Uint8List bytes = ReportPackage(
  xml: layoutXml,
  images: <String, Uint8List>{'logo': pngBytes},
  fonts: <String, ReportFontFiles>{
    'Amiri': ReportFontFiles(regular: regularTtf, bold: boldTtf),
  },
  sampleData: <String, Object?>{
    'customer': 'Preview customer',
    'items': <Map<String, Object?>>[
      <String, Object?>{'name': 'Sample', 'qty': 1, 'price': 1},
    ],
  },
).encode();
File('invoice.qrep').writeAsBytesSync(bytes);
```

Latin text with no registered font is drawn with PDF Helvetica. Arabic needs
a TrueType face in the package or in `fonts:`.

## Inheritance

A report can follow a base report, such as a letterhead that all documents share:

```dart
final ReportPackage offer = ReportInheritance.derive(
  ReportPackage.decode(letterheadBytes),
  report: 'letterhead', // the key you find the base by later
  name: 'Offer',
);

final QudsReportEngine engine = QudsReportEngine.fromPackage(
  offerBytes,
  baseResolver: (String report) => store[report],
);
```

When it opens, everything the report did not change is taken from the base as
it is now: page setup, colors, variables, bands, elements, images, fonts and
subreports. This works property by property, so a title that is larger in the
offer still gets the new text or color of the letterhead. A base can have a
base of its own.

- Elements are matched by name. One that is renamed in the base is a new one.
- The text of an element, the columns and cells of a table, and the series of a
  chart are each taken whole, from the report or from the base.
- Elements removed from the base disappear. Its variables, colors and data
  columns stay, because the report may use them.
- Without a resolver, or when the base is missing or damaged, the copy saved in
  the report is used. `engine.diagnostics` says so.
- Read bases from a database or a server with `ReportInheritance.resolveAsync`,
  and pass the `encode()` of the package it returns to the engine or designer.

- The report script is taken function by function; its other code is one piece.
- A script that replaces one of the base can run it with [`base()`](#scripts).

Only the package keeps the link. `toXml()` writes the whole layout without it.

## Scripts

Scripts change a report while it prints. In the designer they are under
**Script**, for the report, for each band and for each element:

| Script | Runs |
| --- | --- |
| Report script | Once, before the first page. Its functions and variables can be used in all the others and in `{{ }}` |
| Before print of a band | Before the band prints: a detail band without a table, once for each row |
| Before print of an element | Then, for each element of the band. On a table, before each of its rows |
| After print | When the element or band is on the page. Add up totals here |

```js
// Report script
var running = 0;
function level(amount) {
  if (amount > 1000) { return 'high'; }
  return 'normal';
}

// Before print of a text element
if (item.total < 0) { this.color = '#C00000'; this.bold = true; }

// Before print of a table: `this` is the row
if (item.cancelled) { this.visible = false; }
if (item.total > 1000) { this.cells[2].background = '#FFF2CC'; }

// After print of the detail band. The page footer has the text
// "Carried over: {{running}}"
running += item.total;
```

- The language has `var`, `if` / `else`, `for`, `foreach (var r in items)`,
  `while`, `break`, `continue`, `return` and, in the report script, `function`.
  Values are the [expressions](#expressions) of the reports, with all their
  functions. `LOG(value)` adds a message to the warnings.
- `this` is what prints, `band` its band, and elements have their own names:
  `title.text = 'Copy'`. If the data has a value of that name, reading gives
  the data. Lengths are in the unit of the report or a text such as `'5mm'`.
- Changes to the band that prints, and to its elements, are for that time
  only: the next row starts from the design. Changes to other bands, and those
  of the report script, stay.
- Set report variables with `Variables.name = …`.
- A page footer sees the variables as they were at the end of its page. What it
  changes itself is not kept for the next page.
- Word has one header and one footer for all pages of a design page: those of
  the first page they print on. Page numbers do change.
- Reports with page counts are laid out more than once. The variables start
  again each time.
- Scripts have no access to files or the network, and one that does not end is
  stopped. A mistake is a warning with its line, and the report still prints;
  with `strict: true` it is an exception. `engine.validate()` finds what can be
  found before printing.
- Renaming an element does not change the scripts that use its name.

In a report that [inherits](#inheritance), a script replaces that of the base for the same element,
band or function, and `base()` runs the replaced one:

```js
// Before print of an inherited element
base();                       // what the base report does
if (item.total > 1000) { this.background = '#FFF2CC'; }

// Report script
base();                       // declares the variables of the base
function level(amount) {
  if (amount < 0) { return 'refund'; }
  return base(amount);        // `base()` alone passes the same values
}
```

- Without `base()`, the script of the base does not run.
- A base that calls `base()` runs that of its own base, and so on.
- All scripts, also those of the base, call the new function. Functions that do not change need not be
  repeated.
- After **Detach from base** there is nothing left to call, and `base()` is a mistake.

**Scripts** in the toolbar of the designer opens an editor with every band and element, and a button for
what runs before and after each one: those with a script are in color. It has colors,
completion (Ctrl+Space), and what can be used on the right. For inherited scripts it has **Override**
and **Reset to base**. Mistakes show while you type. **Check and
run** also runs the scripts with the preview data, for what only the data can tell.

## SQL queries

A table of the data schema can take its rows from a SQL query. The report holds
the query and the name of a connection, never a server or a password:

```xml
<Table name="orders" connection="oracle"
       sql="SELECT code, total FROM orders WHERE day &gt;= :from">
```

The host holds the connection, as a `ReportSqlConnector`, and runs the queries
before it exports:

```dart
class OracleConnector implements ReportSqlConnector {
  @override
  Future<ReportSqlResult> run(ReportSqlQuery query) async {
    // Send query.sql and query.parameters to your server.
  }
}

final connectors = {'oracle': OracleConnector()};
engine.variables['from'] = DateTime(2026);
final data = await engine.loadQueries(connectors);
final pdf = await engine.exportToPdf(data);
```

`:from` is the variable `from` of the report, passed as a bound parameter. A
list gives one parameter for each item, for `IN (:codes)`. A query that fails,
or that has more rows than allowed, throws a `ReportSqlException` that says
which table it was.

In the studio, give the connectors to `ReportDesignerController.sqlConnectors`.
The toolbar then has **Table from SQL**: write the query, give a value to its new
parameters, run it, tick the columns to print, and the table is on the page.
The rows are never saved in the report.

### A query for each row

The query of a table inside another one runs for each of its rows. `orders` can be a query, or a table
that the host gives.

```xml
<Table name="orders" connection="oracle" sql="SELECT number, client FROM orders"/>
<Table name="orders.lots" connection="oracle" sql="SELECT lot FROM lots WHERE number = :number AND client = :name">
  <Param name="name" value="TRIM(item.client)"/>
</Table>
```

Print it as any list inside of a list, with `dataSet="item.lots"`. In the designer, choose the table in
**For each row of**, in the window of **Table from SQL**.

- `:number` is a column of the row, or of the rows around it, and else a variable of the report.
- A `Param` gives a parameter the value of an expression: of the row (`item`), of the one around it
  (`Parent`), or of another query (`Data.orders[0].client`), which then runs first.
- Rows with the same values run the query once. It can run 5,000 times and give 100,000 rows.
- Queries run before the report prints, so what a script works out comes too late for them. Use a
  calculated column or a `Param`.
- A connector that is a `ReportSqlBatchConnector` gets up to 200 queries at a time, to send them to the
  server together. One query with a join is still faster.

> Users can edit the query, so the server must make sure that it only reads: use
> a database user that can only `SELECT`, and a read-only transaction. The check
> of the engine (`ReportSql.check`) only gives early feedback.

## Expressions

Placeholders are `{{ }}` inside text. A property that is itself an expression
(`visibleWhen`, a calculated column) is parsed without braces.

| | |
| --- | --- |
| **Paths** | `Data.*`, `item.*` on a detail row, `Parent.*` for the row around it, `Group.*`, `Variables.*`, `System.PageNumber`, `System.TotalPages`, `System.CurrentDate`, `System.UserName`, `Row.*` on a shape feature |
| **Math** | `+ - * / %`, `ROUND`, `FLOOR`, `CEIL`, `ABS` |
| **Logic** | `= != < <= > >=`, `and` / `or` / `not`, `IF(cond, a, b)` |
| **Aggregates** | `SUM`, `COUNT`, `AVG`, `MIN`, `MAX` |
| **Weeks** | `WEEK(date)`, `WEEKYEAR(date)`, ISO 8601 |
| **Formats** | `\| n2`, `\| currency:USD`, `\| percent`, `\| date:dd MMM yyyy`, `\| dateAr:` |
| **Amount in words** | `TAFQEET(amount, "SAR")` for Arabic currencies, `AMOUNTWORDS(amount, "USD", "en")` for English or Arabic |

```dart
QudsReportEngine.fromPackage(
  bytes,
  functions: <String, ReportFunction>{
    'VAT': (List<ReportValue> args) =>
        ReportNumber((args.first.asNumber ?? 0) * 0.15),
  },
);
```

## Lists inside of lists

A `Detail` with a `level` prints inside each row of the nearest one before it that is one level up.

```xml
<Section dataSet="orders">
  <Detail height="8mm"><Text …>{{item.number}}</Text></Detail>
</Section>
<Section dataSet="item.lines">
  <GroupHeader height="6mm" repeatOnEveryPage="true"><Text …>Lines of {{Parent.number}}</Text></GroupHeader>
  <Detail level="1" height="6mm"><Text …>{{item.product}}</Text></Detail>
  <GroupFooter height="6mm"><Text …>{{SUM(item.amount) | n2}}</Text></GroupFooter>
</Section>
```

In the designer, drag `orders.lines` from **Fields** onto the report, or choose the band around it in
**Prints inside**.

- `Parent` is the row around the current one, and `Parent.Parent` the one around that.
- Where the lines are a table of their own, `dataSet` is that table and `filter` tells which ones
  belong to the row: `item.order = Parent.id`.
- A list without rows prints neither its header nor its footer.
- A list cannot print inside the rows of a table element. Use texts for the outer rows.

## Groups inside of groups

A group header or footer with a `level` belongs to a group inside of the one before it. 0 is the
outermost, and a list has up to 10.

```xml
<GroupHeader height="7mm" repeatOnEveryPage="true"><Text …>Invoice</Text></GroupHeader>
<GroupHeader level="1" height="8mm" groupBy="item.country"><Text …>{{Group.Key}}</Text></GroupHeader>
<GroupHeader level="2" height="7mm" groupBy="item.customer"><Text …>{{Group.Key}}, {{Group.Outer.Key}}</Text></GroupHeader>
<Detail dataSet="sales" height="5mm"><Text …>{{item.invoice}}</Text></Detail>
<GroupFooter level="2" height="7mm"><Text …>{{SUM(sales.amount) | n2}}</Text></GroupFooter>
<GroupFooter level="1" height="9mm"><Text …>{{SUM(sales.amount) | n2}}</Text></GroupFooter>
```

In the designer, choose **Add group inside** or **Add titles or group above** in the menu of a band,
and change the order with **Group number**.

- A header without `groupBy` prints once, above all groups: the titles of the columns.
- Sums in a footer are those of its group. `Group.Outer` is the group around it.
- Groups print in the order in which they first come in the data. Sort the detail band to change it.

## Design pages

A report can have more pages than its first one, each with its size, orientation, margins and bands.
They print one after the other.

```xml
<QudsReport name="Order" pageSize="A4" visibleWhen="Variables.sheet">
  <Pages><Page template="Labels"/></Pages>
  …
</QudsReport>
```

`Labels` is a report of its own, stored in the `.qrep` like a subreport. Its root can have
`visibleWhen`, to print it only sometimes, and `resetPageNumbers="true"`, to number it from 1.

In the designer, choose **Add page** in the menu of the bands. Tabs above the canvas open the pages, and
their menu duplicates, moves and deletes them.

- Data, variables, colors, formats and the script are those of the report. What a script counts on one
  page is there on the next ones.
- A script, and `engine.setText`, reach elements of the first page by name, but not those of the
  others. Use a variable for them.
- PDF files have each page in its size, Word files a section and Excel files a sheet for each design page.
- With no page to print, there is one empty page and a warning.
- A report that inherits takes each of these pages as a whole: one that it changes no longer follows
  its base.

## Child bands

A `Child` prints right below the band it follows, its host, with the same data. A band can have
several, one below the other.

```xml
<Detail dataSet="items" height="6mm"><Text …>{{item.name}}</Text></Detail>
<Child height="6mm" visibleWhen="item.note &lt;&gt; ''"><Text …>{{item.note}}</Text></Child>
```

In the designer, choose **Add child band** in the menu of the band, or drag **Child** from **Fields**.

- A child band prints only with its host, unless the host has `printChildWhenHidden="true"`.
- It can go to the next page alone. With `keepTogether` on the host, they go together.
- It repeats with a page header, a page footer, or a group header that repeats.
- Below a detail band with a table, it prints once, after the table.

## Rows in columns

```xml
<Detail dataSet="items" height="30mm" columns="3" columnWidth="60mm" columnGap="5mm">…</Detail>
```

- The elements are placed for the first column. Without `columnWidth`, the columns share the width
  between the margins.
- Rows go from side to side, and with `columnOrder="down"` down the page first.
- Columns need a data set, and are not used with a table or a list inside. Group headers and footers
  take the whole width.

## Columns that come from the data

One column for each week, month, or size, as many as the data has:

```xml
<GroupHeader height="6mm" repeatOnEveryPage="true">
  <Text x="10mm" y="0" width="40mm" height="5mm">Item</Text>
  <Text x="50mm" y="0" width="20mm" height="5mm">{{Column.name}}</Text>
  <Text x="70mm" y="0" width="20mm" height="5mm">Total</Text>
</GroupHeader>
<Detail dataSet="items" height="5mm" crossDataSet="Data.weeks" crossLeft="50mm" crossWidth="20mm">
  <Text x="10mm" y="0" width="40mm" height="5mm">{{item.name}}</Text>
  <Text x="50mm" y="0" width="20mm" height="5mm">{{item[Column.field]}}</Text>
  <Text x="70mm" y="0" width="20mm" height="5mm">{{item.total}}</Text>
</Detail>
```

- What the bands of the list have in the zone, from `crossLeft` and as wide as `crossWidth`, prints for
  each row of `crossDataSet`. It works in its group headers and footers, its child bands, and the lists
  inside of it.
- What is after the zone goes to the right of the last column. What covers the zone and more, such as a
  line, grows with the columns.
- `item` is the row and `Column` the column. A cell is `item[Column.field]` when the column names the
  field, `item.values[System.ColumnNumber - 1].amount` when the row has a list in the same order, or
  `SUM(IF(item.week = Column.week, item.amount, 0))` in the footer of a group.
- `crossBy="item.week"` prints one column for each value, also of the same list as the rows.
  `crossSortBy` sorts them.
- When the columns do not fit, all the rows print with the first ones and then again with the next.
  `crossRepeat="false"` leaves out the left part there. Scripts count the rows once.
- In the studio, select the elements of one column and choose **Repeat for each column of…** in their
  menu. The zone is not used with a table.

## Watermark

A text behind the content of every page, such as COPY or DRAFT:

```xml
<Settings>
  <Watermark text="COPY" visibleWhen="Variables.isCopy"/>
</Settings>
```

- It goes from corner to corner, as large as fits. `angle`, `fontSize` (points), `color` and
  `bold="false"` change that. The text and `visibleWhen` can use `System.PageNumber`.
- Bands and shapes with a background cover it. Each design page has its own.
- It prints in the PDF and the preview, not in Word and Excel files.

## Totals at the bottom of the page

```xml
<Detail height="16mm" printAtBottom="true">…</Detail>
<ReportSummary height="22mm" printAtBottom="true">…</ReportSummary>
```

- The band prints right above the page footer. When it does not fit below the rows, it goes to the
  bottom of the next page.
- Bands that follow each other and have it go there together, such as the notes above the totals.
- It works on group footers, the report summary, and detail bands without a table, columns or a list
  inside. With `newPageAfter`, each group has its totals at the bottom of its last page.
- In a subreport, and in Word and Excel files, the band prints right after what is above it.

## Turned texts and barcodes

```xml
<PageHeader height="24mm">
  <Text x="3mm" y="45mm" width="5mm" height="180mm" rotation="90" overhang="true">Company register</Text>
</PageHeader>
```

- `rotation` is 90 (reads upwards), 180 or 270 (downwards). The box stays where it is, and the text
  wraps at its height.
- With `overhang`, a text can end below its band without making it taller, as here in the margin of
  every page.
- Text turned by a quarter is left out of Word files, and is straight in Excel files. A turned text
  prints in one format and is not a field of the PDF.

## Dates in other languages

`<Formats language="ca"/>` sets the names of months and days of the report: `en`, `ca`, `es`, `fr`, `de`
or `ar`. A format can have its own, as in `{{item.day | dateEs:d 'de' MMMM}}`. In Catalan, `'de' MMMM`
gives `d'abril`. `w` and `ww` are the week of the year.

## Rows of boxes

```xml
<Text name="notes" x="10mm" y="0" width="60mm" height="6mm" borderWidth="0.5pt" borderSides="left bottom">{{item.notes}}</Text>
<Text name="discount" x="70mm" y="0" width="20mm" height="6mm" borderWidth="0.5pt" borderSides="left bottom"
      stretch="true" hideZeros="true" format="n2">{{item.discount}}</Text>
```

- `stretch` makes an element as tall as the tallest one of its band, or up to what is below it. It
  works on texts, Word documents, rectangles and vertical lines.
- `borderSides` takes `left`, `top`, `right` and `bottom`, or `none`. Without it, the border is on all
  sides.
- `hideZeros` leaves out placeholders that give zero, but not the text around them. Cells of a table
  have it, too.

- `hideRepeated` prints a value only once while it is that of the row above. It prints again at the top
  of each page and in each group; with rows in columns, not at the top of the page.

Barcodes are `code128`, `gs1128`, `code39`, `ean13`, `qr`, `dataMatrix` or `gs1DataMatrix`. Code 39 has no lower case: letters are
printed and read as capitals. GS1-128 takes its fields with their number in parentheses,
`(01)08412345678905(17)271231(10)LOT7`, and adds the check digit of `(00)`, `(01)` and `(02)` when it is
missing.

A line or a box with `lineStyle="double"` has two lines, each as thick as `strokeWidth`.

## Bold inside a text

```xml
<Text … markup="true">&lt;b&gt;Ref.:&lt;/b&gt; {{item.code}}</Text>
```

With `markup`, `<b>`, `<i>`, `<u>` and `<br>` give their format to what is between them, also when they
come from the data. Any other tag prints as text. Turned texts leave the format out.

## Rows that print several times

```xml
<Detail dataSet="items" copies="item.packages" height="30mm" columns="3">…</Detail>
```

- `copies` is an expression. With 0 or no value the row does not print. A band without a data set prints
  itself as many times.
- `{{System.CopyNumber}}` of `{{System.CopyCount}}` tells which one it is.
- Totals count each row once. A band with a table prints once.

## Paper on a roll

`<QudsReport pageWidth="80mm" pageHeight="200mm" endless="true">` prints one page as tall as it needs.
`pageHeight` is only for the designer, and page breaks do nothing. Word files have pages of the usual kind.

## Pictures from a path

```dart
final QudsReportEngine engine = QudsReportEngine.fromPackage(
  qrepBytes,
  imageLoader: (String path) => readPicture(path),
);
```

The engine reads no files. When the source of an image is neither a picture of the report nor data, it
asks `imageLoader`, once for each path. The path can come from the data: give only pictures, and only from
places that the user may read.

## Subreports

A subreport is a small report stored in the `.qrep` that prints inside a band, at the place and width
of its element. Draw it with the tool **Subreport** and double-click it to edit its content.

It takes the height it needs and goes on over the next pages. In it, `item` is a row of its data set
and `Parent` the row of the band it is in. Its page header and footer print once, at its start and
end; page breaks inside of it do not apply, and its titles are not repeated on the next page.

## Fill elements by name

```dart
final QudsReportEngine engine = QudsReportEngine.fromPackage(qrepBytes);
engine.setText('title', 'Quarterly invoice');
engine.setImage('logo', logoPng);
engine.setVisible('discountNote', false);
engine.elementAs<ReportTextElement>('title').style.color = '#C00000';
final Uint8List pdf = await engine.export(ReportExportFormat.pdf);
```

Names are unique in the template. `setText` / `setImage` / `setVisible`
address the element. Variables and `engine.data` address the values those
elements print.

## Fields to fill in

A text with `editable="true"` is a field of the PDF, and a shape with it is a check box. In the
designer they are the tools **Editable field** and **Check box**, or the properties
**Editable in PDF** and **Check box in PDF**.

```xml
<Text name="signer" x="60mm" y="12mm" width="100mm" height="7mm" editable="true">{{Data.contact}}</Text>
<Rectangle name="agreed" x="60mm" y="62mm" width="5mm" height="5mm" editable="true" checkedWhen="Data.agreed"/>
```

The field has the name of the element; in a band that repeats, the second one is `signer_2`. The text
is what it starts with. PDF/A, Excel, Word and the preview print the text and the tick, and cells of
tables cannot be fields.

## Word documents

A `WordDocument` prints a `.docx` with its own formatting: fonts, colors, lists, tables, pictures,
text boxes, equations and footnotes. In the designer it is the tool **Word document**.

```xml
<WordDocument name="terms" x="10mm" y="10mm" width="190mm" height="40mm" src="terms"/>
```

`src` is the name of a document stored in the report (`documents/terms.docx`, or `.rtf`), or an
expression that gives the bytes of a `.docx` or RTF, plain or in base64, or the text of the RTF. `setDocument('terms', docx)` puts one from code.

For a document that comes from the data, such as the notes of an order, the designer has the tool
**Rich Text**: the same element, with `src="{{item.notes}}"` and `canShrink`. Without a value it
prints nothing, and plain text is printed as text. Of RTF, the fonts,
colors, alignment, indents, lists and simple tables are printed, but not its pictures.

- The text takes the width of the element. It grows over the pages it needs, unless `canGrow="false"`,
  and what is below it moves down. No page break cuts a line.
- `{{ }}` in the text of a stored document are evaluated, with the row of the band too. Those of a
  document that comes from the data are printed as they are.
- The page setup of the document does not apply: neither its margins, columns, headers and footers, nor
  its page breaks. Charts and SmartArt are left out, and a warning says so.
- Fonts that are not registered are replaced: Calibri and Arial by Liberation Sans, Times New Roman by
  Liberation Serif. Lines can then break in other places than in Word.
- The Word and Excel exports get its text, tables and pictures, but not all of the formatting.

## PDF options

```dart
final Uint8List pdf = await engine.exportToPdf(
  const <String, Object?>{},
  options: const PdfSaveOptions(pdfA: true, tagged: true),
);
```

`pdfA` writes PDF/A-oriented catalog extras (embedded fonts are required for
text outside WinAnsi). `tagged` writes a structure tree from the document
outline.

## One object, two hosts

`QudsReportEngine` from this package is the engine the studio and
`QudsReportDesigner` edit. A `.qrep` saved in the studio opens here, and
bytes written here open in the studio.

| You are building | Import |
| --- | --- |
| A server, a CLI, a queue worker | `package:quds_reports/quds_reports.dart` |
| A Flutter designer | `package:quds_office_editor/quds_reports.dart` |
| The desktop app itself | [Quds Report Studio](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/tag/studio-v1.5.0) |

Word, Excel, PowerPoint, and `PdfFile` stay in
[`quds_office_engine`](https://pub.dev/packages/quds_office_engine). This
package is the report door onto that engine.
