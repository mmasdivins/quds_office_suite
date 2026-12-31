/// German texts of the report designer, by the English ones.
const Map<String, String> reportDesignerGerman = <String, String>{
  'Line {0}: {1:m}': 'Zeile {0}: {1:m}',
  'Line {0}': 'Zeile {0}',
  '"{0}" has no property "{1}"': '„{0}“ hat keine Eigenschaft „{1}“',
  '"{0}" has no "{1}" to change': '„{0}“ hat kein änderbares „{1}“',
  'There is no element "{0}"': 'Es gibt kein Element „{0}“',
  'There is no table "{0}"': 'Es gibt keine Tabelle „{0}“',
  'There is no "{0}" in the report script': 'Im Berichtsskript gibt es kein „{0}“',
  '"{0}" is not declared; write "var {1} = …"': '„{0}“ ist nicht deklariert; schreiben Sie „var {1} = …“',
  'To change the variable, write "Variables.{0} = …"': 'Zum Ändern der Variable „Variables.{0} = …“ schreiben',
  '{0}() takes {1} values, not {2}': '{0}() nimmt {1} Werte, nicht {2}',
  '"{0}" has cells 0 to {1}': '„{0}“ hat die Zellen 0 bis {1}',
  'A cell has no "{0}" to change': 'Eine Zelle hat kein änderbares „{0}“',
  '"{0}" cannot be changed': '„{0}“ lässt sich nicht ändern',
  'The data cannot be changed': 'Die Daten lassen sich nicht ändern',
  'Functions belong in the report script': 'Funktionen gehören in das Berichtsskript',
  'Function "{0}" is declared twice': 'Die Funktion „{0}“ ist doppelt deklariert',
  '"{0}" is a reserved name': '„{0}“ ist ein reservierter Name',
  '"{0}" is a function of the reports': '„{0}“ ist schon eine Funktion der Berichte',
  'This does nothing; assign it or call a function': 'Das bewirkt nichts; weisen Sie es zu oder rufen Sie eine Funktion auf',
  'A statement is missing': 'Eine Anweisung fehlt',
  'Data, variables, and bands to drag onto the report': 'Daten, Variablen und Bänder zum Ziehen auf den Bericht',
  'Add tables with the Data button': 'Tabellen über die Schaltfläche „Daten“ hinzufügen',
  'This band always prints at the same place': 'Dieses Band wird immer an derselben Stelle gedruckt',
  'That section already has a band of this kind': 'Dieser Abschnitt hat schon ein solches Band',
  'Bands of the base report cannot be moved': 'Bänder des Basisberichts lassen sich nicht verschieben',
  'This band does not repeat "{0}", so only one value prints': 'Dieses Band wiederholt „{0}“ nicht, daher wird nur ein Wert gedruckt',
  'This table repeats "{0}", not "{1}"': 'Diese Tabelle wiederholt „{0}“, nicht „{1}“',
  'Structure': 'Struktur',
  'The bands and elements of the report, as a tree': 'Die Bänder und Elemente des Berichts als Baum',
  'Scripts': 'Skripte',
  'Edit scripts': 'Skripte bearbeiten',
  'See, write, and check the scripts of the report': 'Die Skripte des Berichts sehen, schreiben und prüfen',
  'Editable field': 'Ausfüllbares Feld',
  'A box that the reader of the PDF can fill in.': 'Ein Feld, das man in der PDF-Datei ausfüllen kann.',
  'Check box': 'Kontrollkästchen',
  'A box that the reader of the PDF can tick.': 'Ein Kästchen, das man in der PDF-Datei ankreuzen kann.',
  'Editable in PDF': 'In PDF ausfüllbar',
  'Check box in PDF': 'Kontrollkästchen in PDF',
  'Ticked when': 'Angekreuzt, wenn',
  'never': 'nie',
  'Check and run': 'Prüfen und ausführen',
  'Before': 'Vorher',
  'After': 'Nachher',
  'Search bands and elements': 'Bänder und Elemente suchen',
  'Inherited from the base report': 'Vom Basisbericht geerbt',
  'Replaces the script of the base report': 'Ersetzt das Skript des Basisberichts',
  'Override': 'Überschreiben',
  'Show that of the base': 'Das der Basis zeigen',
  'Hide that of the base': 'Das der Basis ausblenden',
  'Run the script of the base report': 'Das Skript des Basisberichts ausführen',
  'The base report has no script here': 'Der Basisbericht hat hier kein Skript',
  'base() is for reports that inherit from another one': 'base() ist für Berichte, die von einem anderen erben',
  'Only those with a script': 'Nur die mit Skript',
  'Discard the changes to the scripts?': 'Änderungen an den Skripten verwerfen?',
  'Keep editing': 'Weiter bearbeiten',
  'Discard': 'Verwerfen',
  'Save': 'Speichern',
  'Cancel': 'Abbrechen',
  'Help': 'Hilfe',
  'Search': 'Suchen',
  'Statements': 'Anweisungen',
  'Functions': 'Funktionen',
  'No mistakes in what is written. "Check and run" also runs the scripts with the preview data.': 'Im Text sind keine Fehler. „Prüfen und ausführen“ führt die Skripte auch mit den Vorschaudaten aus.',
  'The scripts ran with the preview data without problems.': 'Die Skripte liefen mit den Vorschaudaten ohne Probleme.',
  'Declare a variable': 'Variable deklarieren',
  'Condition': 'Bedingung',
  'Repeat for each row': 'Für jede Zeile wiederholen',
  'Repeat with a counter': 'Mit Zähler wiederholen',
  'Repeat while it is true': 'Wiederholen, solange es stimmt',
  'Function of the report script': 'Funktion des Berichtsskripts',
  'Add a message to the warnings': 'Meldung zu den Warnungen hinzufügen',
  'Comment': 'Kommentar',
  'Ctrl+Space shows what can be written at the cursor.': 'Strg+Leertaste zeigt, was an der Schreibmarke möglich ist.',
  'Problems': 'Probleme',
  'Unreadable file': 'Datei nicht lesbar',
  'Formula error': 'Fehler in der Formel',
  'Unknown function': 'Unbekannte Funktion',
  'Size or position': 'Größe oder Position',
  'Missing value': 'Fehlender Wert',
  'Duplicate name': 'Doppelter Name',
  'Invalid value': 'Ungültiger Wert',
  'Report structure': 'Aufbau des Berichts',
  'Not supported': 'Nicht unterstützt',
  'The file is damaged or is not a Quds report.':
      'Die Datei ist beschädigt oder kein Quds-Bericht.',
  'Check the brackets, quotes, and operators of the formula.':
      'Prüfen Sie Klammern, Anführungszeichen und Operatoren der Formel.',
  'Check the spelling of the function name.':
      'Prüfen Sie, wie der Name der Funktion geschrieben ist.',
  'Move or resize the element so it fits its band and the page.':
      'Verschieben Sie das Element oder ändern Sie seine Größe, bis es in den Bereich und auf die Seite passt.',
  'Fill in the missing value.': 'Tragen Sie den fehlenden Wert ein.',
  'Give each one a different name.': 'Geben Sie jedem einen eigenen Namen.',
  'Enter the value in the form the property expects.':
      'Geben Sie den Wert so ein, wie die Eigenschaft ihn erwartet.',
  'Check which band holds the element and which data set it uses.':
      'Prüfen Sie, in welchem Bereich das Element steht und welche Datenmenge es verwendet.',
  'This version does not support this part of the file.':
      'Diese Version unterstützt diesen Teil der Datei nicht.',
  'Found when the file was opened': 'Beim Öffnen der Datei gefunden',
  'Bands': 'Bereiche',
  'File': 'Datei',
  'Cell': 'Zelle',
  'Footer cell': 'Fußzelle',
  'Margins': 'Ränder',
  'Extends below the band height': 'Reicht unten über den Bereich hinaus',
  'Extends past the page edge': 'Reicht über den Rand der Seite hinaus',
  'Band is taller than the printable page height':
      'Der Bereich ist höher als die druckbare Seite',
  'No Detail band; data rows will not print':
      'Kein Detailbereich; Datenzeilen werden nicht gedruckt',
  'Group bands need a Detail band':
      'Gruppenbereiche brauchen einen Detailbereich',
  'Page header + footer leave no room for content':
      'Seitenkopf und Seitenfuß lassen keinen Platz für den Inhalt',
  'Margins leave no printable area': 'Die Ränder lassen keine druckbare Fläche',
  'dataSet is only used on the Detail band':
      'dataSet wird nur im Detailbereich verwendet',
  'Table outside Detail needs dataSet to repeat rows':
      'Eine Tabelle außerhalb des Detailbereichs braucht dataSet, um Zeilen zu wiederholen',
  'Table in Detail without a dataSet prints one empty row':
      'Eine Tabelle im Detailbereich ohne dataSet druckt eine leere Zeile',
  'Chart in Detail without a dataSet plots one row':
      'Ein Diagramm im Detailbereich ohne dataSet zeigt nur eine Zeile',
  'Detail supports one repeating Table':
      'Der Detailbereich kann nur eine wiederholte Tabelle enthalten',
  'Chart has no <Series> or <Point>; it prints empty':
      'Das Diagramm hat weder <Series> noch <Point>; es bleibt leer',
  'Image has no source': 'Das Bild hat keine Quelle',
  'Image needs width and height': 'Das Bild braucht Breite und Höhe',
  'Barcode needs width and height': 'Der Barcode braucht Breite und Höhe',
  'Shape needs width and height': 'Die Form braucht Breite und Höhe',
  'Chart needs width and height': 'Das Diagramm braucht Breite und Höhe',
  'No width; using the remaining line width':
      'Keine Breite; der Rest der Zeile wird verwendet',
  'width must not be negative': 'width darf nicht negativ sein',
  'height must not be negative': 'height darf nicht negativ sein',
  'limit must not be negative': 'limit darf nicht negativ sein',
  'Expression is empty': 'Der Ausdruck ist leer',
  'Unknown element ignored': 'Unbekanntes Element übergangen',
  'Unknown setting ignored': 'Unbekannte Einstellung übergangen',
  'Unknown band': 'Unbekannter Bereich',
  'Band outside <Bands>; accepted': 'Bereich außerhalb von <Bands>; angenommen',
  'No <Bands> section': 'Kein Abschnitt <Bands>',
  'Empty document': 'Leeres Dokument',
  'Root element must be <QudsReport>':
      'Das oberste Element muss <QudsReport> sein',
  'Element needs a type': 'Das Element braucht einen Typ',
  'Color needs name and value': 'Die Farbe braucht Namen und Wert',
  'Duplicate variable name': 'Doppelter Name einer Variablen',
  'Duplicate table': 'Doppelte Tabelle',
  'Duplicate column': 'Doppelte Spalte',
  'Duplicate field': 'Doppeltes Feld',
  'Variable needs a name': 'Die Variable braucht einen Namen',
  'Table needs a name': 'Die Tabelle braucht einen Namen',
  'Column needs a name': 'Die Spalte braucht einen Namen',
  'Field needs a name': 'Das Feld braucht einen Namen',
  'Table needs at least one <Column>':
      'Die Tabelle braucht mindestens eine <Column>',
  'Series needs a value expression':
      'Die Datenreihe braucht einen Ausdruck für den Wert',
  'Point needs a value': 'Der Punkt braucht einen Wert',
  'Data-bound chart needs a category expression':
      'Ein Diagramm mit Daten braucht einen Ausdruck für die Kategorie',
  'Unexpected end of expression': 'Der Ausdruck endet unerwartet',
  'Empty placeholder': 'Leerer Platzhalter',
  'Unclosed "{{"': '„{{“ ist nicht geschlossen',
  'Unterminated string': 'Text ohne schließendes Anführungszeichen',
  'Expected a member name after "."': 'Nach „.“ fehlt der Name eines Feldes',
  'in': 'in',
  'at character': 'bei Zeichen',
  'Properties': 'Eigenschaften',
  'Variables': 'Variablen',
  'Images': 'Bilder',
  'Fonts': 'Schriften',
  'Diagnostics': 'Diagnose',
  'No problems found.': 'Keine Probleme gefunden.',
  'Report properties': 'Eigenschaften des Berichts',
  'Shared properties of the selection': 'Gemeinsame Eigenschaften der Auswahl',
  'Report settings': 'Einstellungen des Berichts',
  'Report': 'Bericht',
  'Band': 'Bereich',
  'band': 'Bereich',
  'Data': 'Daten',
  'Column': 'Spalte',
  'Text': 'Text',
  'Image': 'Bild',
  'Table': 'Tabelle',
  'QR code': 'QR-Code',
  'Barcode': 'Barcode',
  'Line': 'Linie',
  'Ellipse': 'Ellipse',
  'Rectangle': 'Rechteck',
  'Chart': 'Diagramm',
  'Shape': 'Form',
  'Report Header': 'Berichtskopf',
  'Page Header': 'Seitenkopf',
  'Group Header': 'Gruppenkopf',
  'Detail': 'Detail',
  'Group Footer': 'Gruppenfuß',
  'Page Footer': 'Seitenfuß',
  'Report Summary': 'Berichtsende',
  'Child': 'Unterband',
  'Add child band': 'Unterband hinzufügen',
  'Child if hidden': 'Unterband trotzdem',
  'A child band goes below another band: add that one first':
      'Ein Unterband steht unter einem anderen Band: zuerst dieses hinzufügen',
  'Column width': 'Spaltenbreite',
  'Print at bottom': 'Am Seitenende drucken',
  'Column gap': 'Spaltenabstand',
  'Fill first': 'Zuerst füllen',
  'Columns from data':
      'Spalten aus Daten',
  'Columns from':
      'Spalten aus',
  'Zone start':
      'Beginn der Zone',
  'Zone width':
      'Breite der Zone',
  'One for each':
      'Eine für jeden Wert',
  'Sort columns by':
      'Spalten sortieren nach',
  'Repeat left part':
      'Linken Teil wiederholen',
  'Repeat for each column of…':
      'Für jede Spalte wiederholen aus …',
  'One column for each row of':
      'Eine Spalte für jede Zeile von',
  'The columns of the data are not used with a table. Use texts instead':
      'Die Spalten aus den Daten gelten nicht mit einer Tabelle. Verwenden Sie stattdessen Texte',
  'The columns of the data need the width of the zone that repeats':
      'Die Spalten aus den Daten brauchen die Breite der Zone, die sich wiederholt',
  'The zone that repeats does not fit between the margins':
      'Die Zone, die sich wiederholt, passt nicht zwischen die Ränder',
  'The columns of the data do not fit between the margins':
      'Die Spalten aus den Daten passen nicht zwischen die Ränder',
  'The rows print one below the other when the columns come from the data':
      'Die Zeilen werden untereinander gedruckt, wenn die Spalten aus den Daten kommen',
  'Add a detail band first':
      'Fügen Sie zuerst ein Detailband hinzu',
  'across': 'quer',
  'down': 'nach unten',
  'Report header': 'Berichtskopf',
  'Page header': 'Seitenkopf',
  'Group header': 'Gruppenkopf',
  'Group footer': 'Gruppenfuß',
  'Page footer': 'Seitenfuß',
  'Report summary': 'Berichtsende',
  'Layout': 'Anordnung',
  'Font': 'Schrift',
  'Box': 'Rahmen',
  'Style': 'Stil',
  'Paging': 'Seitenumbruch',
  'Page': 'Seite',
  'Totals': 'Summen',
  'Series': 'Datenreihen',
  'Sample data': 'Beispieldaten',
  'Fields': 'Felder',
  'Palette': 'Palette',
  'Name': 'Name',
  'Width': 'Breite',
  'Height': 'Höhe',
  'Visible when': 'Sichtbar, wenn',
  'Source': 'Quelle',
  'Fit': 'Einpassen',
  'Symbology': 'Art des Codes',
  'Show text': 'Text anzeigen',
  'Font size': 'Schriftgröße',
  'Color': 'Farbe',
  'Background': 'Hintergrund',
  'Kind': 'Art',
  'Stroke': 'Kontur',
  'Stroke width': 'Konturstärke',
  'Line style': 'Linienart',
  'Rising': 'Steigend',
  'Fill': 'Füllung',
  'Corner radius': 'Eckenradius',
  'Chart type': 'Diagrammtyp',
  'Percent stacked bar': 'Säulen, gestapelt auf 100 %',
  'Stacked area': 'Fläche, gestapelt',
  'Combo': 'Säulen und Linie',
  'Waterfall': 'Wasserfall',
  'Gauge': 'Tacho',
  'Bullet': 'Bullet',
  'Funnel': 'Trichter',
  'Shape map': 'Karte aus Formen',
  'Map': 'Karte',
  'Remove map file': 'Kartendatei entfernen',
  'Region color': 'Farbe der Region',
  'Row.color — #hex or a palette name for each region':
      'Row.color — #hex oder ein Name aus der Palette für jede Region',
  'This file is not longitude and latitude. Reproject it to WGS84 (EPSG:4326) and import it again.':
      'Diese Datei verwendet nicht Länge und Breite. Rechnen Sie sie in WGS84 (EPSG:4326) um und importieren Sie sie noch einmal.',
  'Shapes': 'Formen',
  'Region key': 'Regionsschlüssel',
  'LY, LBY, or Libya': 'LY, LBY oder Libya',
  'Row.code — the column that matches the shape key':
      'Row.code — die Spalte, die zum Schlüssel der Form passt',
  'Row.amount — the number colored on each region':
      'Row.amount — die Zahl, nach der jede Region gefärbt wird',
  'Shape key field': 'Schlüsselfeld',
  'Attribute that matches the table, such as a district code':
      'Merkmal, das zur Tabelle passt, etwa eine Kreiskennzahl',
  'Label field': 'Namensfeld',
  'The column drawn on each region': 'Die Spalte, die auf jeder Region steht',
  'A map column, or a formula such as CONCAT(name, "\\n", code) or CONCAT(Row.name, "\\n", Row.code)':
      'Eine Spalte der Karte oder eine Formel wie CONCAT(name, "\\n", code) oder CONCAT(Row.name, "\\n", Row.code)',
  'Region labels': 'Regionsnamen',
  'Low color': 'Farbe: niedrig',
  'High color': 'Farbe: hoch',
  'Empty color': 'Farbe: leer',
  'Import shapes…': 'Formen importieren …',
  'world': 'Welt',
  'Scatter': 'Punkte',
  'Bubble': 'Blasen',
  'Radar': 'Netz',
  'Heatmap': 'Heatmap',
  'Sparkline': 'Sparkline',
  'Extruded bar': 'Säulen, räumlich',
  'Extruded pie': 'Kreis, räumlich',
  'Extruded donut': 'Ring, räumlich',
  'Plot': 'Darstellung',
  'Smooth': 'Geglättet',
  'Markers': 'Markierungen',
  'On': 'An',
  'Off': 'Aus',
  'Marker size': 'Punktgröße',
  'Line width': 'Linienstärke',
  'Depth': 'Tiefe',
  'Skew': 'Neigung',
  'Hole': 'Loch',
  'Start angle': 'Startwinkel',
  'Axis minimum': 'Achse: Min.',
  'Axis maximum': 'Achse: Max.',
  'Secondary minimum': '2. Achse: Min.',
  'Secondary maximum': '2. Achse: Max.',
  'Target': 'Zielwert',
  'Range bands': 'Wertebereiche',
  'Percent labels': 'Prozentwerte',
  'Last is total': 'Letzter: Summe',
  'Increase color': 'Farbe für Zunahme',
  'Decrease color': 'Farbe für Abnahme',
  'Total color': 'Farbe für Summe',
  'Series style': 'Stil der Datenreihe',
  'Secondary axis': 'Zweite Achse',
  'X value': 'X-Wert',
  'Size value': 'Wert für die Größe',
  'Point total': 'Punkt: Summe',
  'Title': 'Titel',
  'Chart title': 'Titel des Diagramms',
  'Legend': 'Legende',
  'Value labels': 'Werte anzeigen',
  'Grid lines': 'Gitterlinien',
  'Axes': 'Achsen',
  'Value format': 'Format der Werte',
  'Data set': 'Datenmenge',
  'Category': 'Kategorie',
  'Aggregate': 'Zusammenfassen',
  'Sort by': 'Sortieren nach',
  'Descending': 'Absteigend',
  'Top N (0 = all)': 'Top N (0 = alle)',
  'Static points': 'Feste Punkte',
  'Series (0 = static points)': 'Datenreihen (0 = feste Punkte)',
  'Font family': 'Schriftfamilie',
  'Text color': 'Textfarbe',
  'Value': 'Wert',
  'Ask before preview': 'Vorher fragen',
  'Required': 'Pflichtfeld',
  'Label': 'Beschriftung',
  'Border color': 'Rahmenfarbe',
  'Border width': 'Rahmenstärke',
  'Format': 'Format',
  'Align': 'Ausrichtung',
  'Vertical align': 'Vertikal',
  'Direction': 'Schreibrichtung',
  'Can grow': 'Kann wachsen',
  'En': 'Englisch',
  'Ca': 'Katalanisch',
  'Es': 'Spanisch',
  'Fr': 'Französisch',
  'De': 'Deutsch',
  'Ar': 'Arabisch',
  'Can leave the band': 'Darf über das Band hinausgehen',
  'Can shrink': 'Kann schrumpfen',
  'Stretch to band': 'An Bandhöhe anpassen',
  'Hide zeros': 'Nullen ausblenden',
  'Format tags': 'Formatmarken',
  'Hide repeated': 'Wiederholtes ausblenden',
  'Print times': 'Anzahl Drucke',
  'Another page or subreport has that name': 'Eine andere Seite oder ein Unterbericht hat diesen Namen',
  'A page name has letters without accents, digits, - and _': 'Ein Seitenname besteht aus Buchstaben ohne Akzente, Ziffern, - und _',
  'Add page': 'Seite hinzufügen',
  'Page options': 'Seitenoptionen',
  'Duplicate page': 'Seite duplizieren',
  'Move page before': 'Seite nach vorne',
  'Move page after': 'Seite nach hinten',
  'Delete page': 'Seite löschen',
  'Name, size and when it prints': 'Name, Größe und wann sie gedruckt wird',
  'Restart page numbers': 'Seitenzahlen neu beginnen',
  'This page cannot be read': 'Diese Seite kann nicht gelesen werden',
  'Add group inside': 'Gruppe innerhalb hinzufügen',
  'Add titles or group above': 'Titel oder Gruppe darüber hinzufügen',
  'Group number': 'Gruppennummer',
  'This list has too many groups': 'Diese Liste hat zu viele Gruppen',
  'The groups of the base report cannot be changed': 'Die Gruppen des Basisberichts können nicht geändert werden',
  'Endless paper': 'Endlospapier',
  'Watermark': 'Wasserzeichen',
  'Data matrix': 'Data Matrix',
  'Gs1 data matrix': 'GS1 Data Matrix',
  'once': 'einmal',
  'Border left': 'Rahmen links',
  'Border top': 'Rahmen oben',
  'Border right': 'Rahmen rechts',
  'Border bottom': 'Rahmen unten',
  'Word wrap': 'Zeilenumbruch',
  'Padding': 'Innenabstand',
  'Line spacing': 'Zeilenabstand',
  'Family': 'Familie',
  'Size': 'Größe',
  'Bold': 'Fett',
  'Italic': 'Kursiv',
  'Underline': 'Unterstrichen',
  'Columns': 'Spalten',
  'Show header': 'Kopf anzeigen',
  'Repeat header': 'Kopf wiederholen',
  'Show grid': 'Gitter anzeigen',
  'Totals row': 'Summenzeile',
  'Row height': 'Zeilenhöhe',
  'Header height': 'Kopf: Höhe',
  'Cell padding': 'Zellenabstand',
  'Header font size': 'Kopf: Schriftgröße',
  'Bold header': 'Kopf: Fett',
  'Header fill': 'Kopf: Füllung',
  'Header text': 'Kopf: Textfarbe',
  'Stripe fill': 'Jede 2. Zeile',
  'Grid color': 'Farbe des Gitters',
  'Grid width': 'Stärke des Gitters',
  'Header': 'Kopf',
  'Field': 'Feld',
  'Filter': 'Filter',
  'Group by': 'Gruppieren nach',
  'Print on first page': 'Auf erster Seite',
  'Print on last page': 'Auf letzter Seite',
  'New page before': 'Neue Seite davor',
  'New page after': 'Neue Seite danach',
  'Keep together': 'Zusammenhalten',
  'Repeat on every page': 'Auf jeder Seite',
  'Right to left': 'Rechts nach links',
  'Mirror layout in RTL': 'Spiegeln bei RTL',
  'Default font': 'Standardschrift',
  'Default font size': 'Standardgröße',
  'Unit': 'Einheit',
  'Page size': 'Seitengröße',
  'Orientation': 'Seitenformat',
  'X measured from': 'X gemessen von',
  'X (RTL)': 'X (RTL)',
  'Type': 'Typ',
  'Insert format': 'Einfügeformat',
  'Description': 'Beschreibung',
  'Formula': 'Formel',
  'Error': 'Fehler',
  'Row': 'Zeile',
  'Items': 'Einträge',
  'Date': 'Datum',
  'auto': 'automatisch',
  'inherit': 'geerbt',
  'none': 'keine',
  'always': 'immer',
  'all rows': 'alle Zeilen',
  'text, {{ }} allowed': 'Text, {{ }} ist möglich',
  'shown in autocomplete': 'erscheint in der Vervollständigung',
  'comma separated colors': 'Farben, durch Komma getrennt',
  'Embedded image name, data URI, or {{expression}}':
      'Name eines eingebetteten Bildes, Daten-URI oder {{Ausdruck}}',
  'Letters, digits, _ and -; used as <Image source="…">':
      'Buchstaben, Ziffern, _ und -; für <Image source="…">',
  'Filter installed fonts': 'Installierte Schriften filtern',
  'Type to search': 'Zum Suchen tippen',
  'stored values': 'gespeicherte Werte',
  'qty * price — columns of this table by name':
      'qty * price — Spalten dieser Tabelle mit ihrem Namen',
  'None': 'Ohne',
  'Auto': 'Automatisch',
  'RTL': 'RTL',
  'LTR': 'LTR',
  'QR': 'QR',
  'PT': 'pt',
  'MM': 'mm',
  'CM': 'cm',
  'PX': 'px',
  'IN': 'Zoll',
  'Left': 'Links',
  'Right': 'Rechts',
  'Center': 'Mitte',
  'Top': 'Oben',
  'Middle': 'Mitte',
  'Bottom': 'Unten',
  'Justify': 'Blocksatz',
  'Start': 'Anfang',
  'End': 'Ende',
  'Contain': 'Einpassen',
  'Cover': 'Ausfüllen',
  'Fill width': 'Breite füllen',
  'Stretch': 'Strecken',
  'Portrait': 'Hochformat',
  'Landscape': 'Querformat',
  'Solid': 'Durchgezogen',
  'Dashed': 'Gestrichelt',
  'Dotted': 'Gepunktet',
  'Double': 'Doppelt',
  'Rounded rectangle': 'Rechteck mit runden Ecken',
  'Bar': 'Säulen',
  'Column chart': 'Säulen',
  'Pie': 'Kreis',
  'Donut': 'Ring',
  'Area': 'Fläche',
  'Sum': 'Summe',
  'Count': 'Anzahl',
  'Average': 'Durchschnitt',
  'Min': 'Minimum',
  'Max': 'Maximum',
  'Number': 'Zahl',
  'Boolean': 'Ja/Nein',
  'List': 'Liste',
  'Expression': 'Ausdruck',
  'Currency': 'Währung',
  'Percent': 'Prozent',
  'Integer': 'Ganze Zahl',
  'Decimal': 'Dezimalzahl',
  'Remove': 'Entfernen',
  'Delete': 'Löschen',
  'Rename': 'Umbenennen',
  'Add color': 'Farbe hinzufügen',
  'Add variable': 'Variable hinzufügen',
  'Insert into report': 'In den Bericht einfügen',
  'Import image…': 'Bild importieren …',
  'Replace image…': 'Bild ersetzen …',
  'Replace': 'Ersetzen',
  'The chosen file is not a PNG or JPEG image':
      'Die gewählte Datei ist kein PNG- oder JPEG-Bild',
  'Import font file…': 'Schriftdatei importieren …',
  'Remove image': 'Bild entfernen',
  'Remove font': 'Schrift entfernen',
  'Remove variable': 'Variable entfernen',
  'Embed': 'Einbetten',
  'Embedding…': 'Wird eingebettet …',
  'New field': 'Neues Feld',
  'Delete field': 'Feld löschen',
  'Add row': 'Zeile hinzufügen',
  'Add column': 'Spalte hinzufügen',
  'Add calculated column': 'Berechnete Spalte hinzufügen',
  'Add constant column': 'Spalte mit festem Wert hinzufügen',
  'Value on every row': 'Wert in jeder Zeile',
  'Writes this into every row': 'Schreibt das in jede Zeile',
  'Attributes of the map file': 'Merkmale der Kartendatei',
  'Rows come from the map file': 'Die Zeilen kommen aus der Kartendatei',
  'This table comes from the map file. Remove the map file to drop it.':
      'Diese Tabelle kommt aus der Kartendatei. Entfernen Sie die Kartendatei, um sie loszuwerden.',
  'Delete table': 'Tabelle löschen',
  'Delete column': 'Spalte löschen',
  'New table': 'Neue Tabelle',
  'Import CSV / JSON…': 'CSV / JSON importieren …',
  'Discard sample data': 'Beispieldaten verwerfen',
  'Add field': 'Feld hinzufügen',
  'Remove last column': 'Letzte Spalte entfernen',
  'Embedded fonts': 'Eingebettete Schriften',
  'Add a font': 'Schrift hinzufügen',
  'Installed font…': 'Installierte Schrift …',
  'Add an installed font': 'Eine installierte Schrift hinzufügen',
  'Search installed fonts': 'Installierte Schriften durchsuchen',
  'Type to search, then pick a font':
      'Zum Suchen tippen, dann eine Schrift wählen',
  'No embedded fonts yet': 'Noch keine eingebetteten Schriften',
  'Embedded fonts are saved inside the .qrep so the report looks the same on every machine.':
      'Eingebettete Schriften werden in der .qrep-Datei gespeichert, damit der Bericht auf jedem Gerät gleich aussieht.',
  'Report default': 'Standard des Berichts',
  'Make report default': 'Als Standard des Berichts verwenden',
  'Used by': 'Verwendet von',
  'All text without its own font': 'Aller Text ohne eigene Schrift',
  'No elements': 'Keine Elemente',
  'Regular': 'Normal',
  'Regular + Bold': 'Normal + Fett',
  'In this report': 'In diesem Bericht',
  'Installed on this device': 'Auf diesem Gerät installiert',
  'Built in': 'Mitgeliefert',
  'Looking for installed fonts…': 'Installierte Schriften werden gesucht …',
  'No installed font matches': 'Keine passende installierte Schrift',
  'No embeddable TrueType fonts found':
      'Keine TrueType-Schrift zum Einbetten gefunden',
  'Could not list installed fonts':
      'Die installierten Schriften ließen sich nicht auflisten',
  'Embedded images': 'Eingebettete Bilder',
  'No embedded images yet': 'Noch keine eingebetteten Bilder',
  'Imported images are saved inside the .qrep.':
      'Importierte Bilder werden in der .qrep-Datei gespeichert.',
  'No embedded images. The host app has not enabled image import.':
      'Keine eingebetteten Bilder. Die App erlaubt hier keinen Import von Bildern.',
  'Template variables': 'Variablen der Vorlage',
  'New folder': 'Neuer Ordner',
  'Expand all': 'Alle ausklappen',
  'Collapse all': 'Alle einklappen',
  'Variable': 'Variable',
  'Folder': 'Ordner',
  'Folder name': 'Name des Ordners',
  'Add variable here': 'Hier eine Variable hinzufügen',
  'Delete folder': 'Ordner löschen',
  'Select a variable or folder to edit it.':
      'Wählen Sie eine Variable oder einen Ordner zum Bearbeiten.',
  'No template variables yet': 'Noch keine Variablen in der Vorlage',
  'Variables hold values you reuse across the report, such as a company name or a tax rate. Use dots to group them: stats.sum.':
      'Variablen enthalten Werte, die im Bericht mehrmals vorkommen, etwa den Namen der Firma oder einen Steuersatz. Punkte bilden Gruppen: stats.sum.',
  'No template variables.': 'Keine Variablen in der Vorlage.',
  'Reference': 'Verweis',
  'Templates': 'Vorlagen',
  'Start from a ready-made report': 'Mit einem fertigen Bericht beginnen',
  'Insert or edit template variables':
      'Variablen der Vorlage einfügen oder bearbeiten',
  'Blank report': 'Leerer Bericht',
  'New variable…': 'Neue Variable …',
  'Edit variables': 'Variablen bearbeiten',
  'Insert at the caret': 'An der Schreibmarke einfügen',
  'Insert as a text box': 'Als Textfeld einfügen',
  'Select (Esc)': 'Auswählen (Esc)',
  'Insert': 'Einfügen',
  'Pick, move, and resize what is already on the page.':
      'Auswählen, verschieben und in der Größe ändern, was schon auf der Seite steht.',
  'Fixed words, or a field such as {{Data.customer}}.':
      'Fester Text oder ein Feld wie {{Data.customer}}.',
  'Page number': 'Seitenzahl',
  'Prints the number of this page.': 'Druckt die Nummer dieser Seite.',
  'Page count': 'Anzahl der Seiten',
  'This page and the page count, such as 2 / 5.':
      'Diese Seite und die Anzahl der Seiten, etwa 2 / 5.',
  'Print date': 'Druckdatum',
  'The date the report is printed.':
      'Das Datum, an dem der Bericht gedruckt wird.',
  'Report name': 'Name des Berichts',
  'The name stored on the report.': 'Der Name, der im Bericht gespeichert ist.',
  'Row number': 'Zeilennummer',
  '1, 2, 3… for the current record. Place it in the detail band.':
      '1, 2, 3 … für den aktuellen Datensatz. Gehört in den Detailbereich.',
  'Column total': 'Summe einer Spalte',
  'The sum of a column. Change Row.total to your own field.':
      'Die Summe einer Spalte. Setzen Sie statt Row.total Ihr eigenes Feld ein.',
  'Signature': 'Unterschrift',
  'A line to sign on, with a caption underneath.':
      'Eine Linie zum Unterschreiben mit einer Zeile darunter.',
  'A picture. Import a PNG or JPEG and it is stored inside the report.':
      'Ein Bild. Importieren Sie PNG oder JPEG; es wird im Bericht gespeichert.',
  'One row for every record. Bind each column to a field.':
      'Eine Zeile je Datensatz. Verbinden Sie jede Spalte mit einem Feld.',
  'A Code 128, GS1-128, Code 39 or EAN-13 barcode from a number or a field.':
      'Ein Barcode (Code 128, GS1-128, Code 39, EAN-13) aus einer Zahl oder einem Feld.',
  'A QR code or Data Matrix for a link, a reference, or a field.':
      'Ein quadratischer Code für einen Link, ein Zeichen oder ein Feld.',
  'A straight rule for separators and underlines.':
      'Eine gerade Linie zum Trennen und Unterstreichen.',
  'A box. Fill it, or leave it as an outline.':
      'Ein Kasten, gefüllt oder nur als Umriss.',
  'Rounded box': 'Kasten mit runden Ecken',
  'A box with rounded corners, for a card or a frame.':
      'Ein Kasten mit runden Ecken, für eine Karte oder einen Rahmen.',
  'A circle or an oval.': 'Ein Kreis oder ein Oval.',
  'Columns, lines, pies, and the other charts, bound to a table.':
      'Säulen, Linien, Kreise und die übrigen Diagramme, verbunden mit einer Tabelle.',
  'Regions from a shape file. Color each one from a column, joined by a key.':
      'Regionen aus einer Datei mit Formen. Jede wird nach einer Spalte gefärbt, verbunden über einen Schlüssel.',
  'Text box': 'Textfeld',
  'Repeating table': 'Wiederholte Tabelle',
  'Undo (Ctrl+Z)': 'Rückgängig (Strg+Z)',
  'Redo (Ctrl+Y)': 'Wiederholen (Strg+Y)',
  'Duplicate (Ctrl+D)': 'Duplizieren (Strg+D)',
  'Delete (Del)': 'Löschen (Entf)',
  'Add band': 'Bereich hinzufügen',
  'Grid and snapping': 'Gitter und Einrasten',
  'Zoom out (Ctrl+-)': 'Verkleinern (Strg+-)',
  'Zoom in (Ctrl+=)': 'Vergrößern (Strg+=)',
  'Fit page width': 'An Seitenbreite anpassen',
  'Export with preview data': 'Mit den Daten der Vorschau exportieren',
  'Export': 'Exportieren',
  'PDF document': 'PDF-Dokument',
  'Excel workbook': 'Excel-Arbeitsmappe',
  'Word document': 'Word-Dokument',
  'Rich Text': 'Formatierter Text',
  'Formatted text from a field of the data that holds a .docx or RTF, such as the notes of a line.':
      'Formatierter Text aus einem Datenfeld mit einer .docx oder RTF, zum Beispiel die Bemerkungen einer Zeile.',
  'Field with the .docx or RTF, such as {{item.notes}}':
      'Feld mit der .docx oder RTF, zum Beispiel {{item.notes}}',
  'A small report inside this one. Double-click it to edit what it prints.':
      'Ein kleiner Bericht in diesem. Ein Doppelklick öffnet seinen Inhalt.',
  'Edit content…': 'Inhalt bearbeiten…',
  'Back to the report': 'Zurück zum Bericht',
  'This subreport cannot be read':
      'Dieser Unterbericht kann nicht gelesen werden',
  'Prints inside': 'Druckt innerhalb von',
  'Level must be a whole number': 'Die Ebene muss eine ganze Zahl sein',
  'There is no detail band above to print this one inside':
      'Darüber gibt es kein Detailband, in dem dieses drucken könnte',
  'The detail band above has a table: nothing can print inside its rows. Use texts instead of a table':
      'Das Detailband darüber hat eine Tabelle: In ihren Zeilen kann nichts drucken. Texte statt einer Tabelle verwenden',
  'A list cannot print inside the rows of a table':
      'Eine Liste kann nicht in den Zeilen einer Tabelle drucken',
  'Align left': 'Links ausrichten',
  'Align centers': 'Horizontal zentrieren',
  'Align right': 'Rechts ausrichten',
  'Align top': 'Oben ausrichten',
  'Align middles': 'Vertikal zentrieren',
  'Align bottom': 'Unten ausrichten',
  'Same width': 'Gleiche Breite',
  'Same height': 'Gleiche Höhe',
  'Design': 'Entwurf',
  'Preview': 'Vorschau',
  'Live preview (F5)': 'Live-Vorschau (F5)',
  'Back to design (F5)': 'Zurück zum Entwurf (F5)',
  'Back to design (F6)': 'Zurück zum Entwurf (F6)',
  'Explore and edit the report data (F6)':
      'Daten des Berichts ansehen und bearbeiten (F6)',
  'Edit text': 'Text bearbeiten',
  'Cut': 'Ausschneiden',
  'Copy': 'Kopieren',
  'Paste': 'Einfügen',
  'Duplicate': 'Duplizieren',
  'Bring to front': 'In den Vordergrund',
  'Send to back': 'In den Hintergrund',
  'Edit cell': 'Zelle bearbeiten',
  'Clear cell': 'Zelle leeren',
  'Insert row above': 'Zeile darüber einfügen',
  'Insert row below': 'Zeile darunter einfügen',
  'Delete row': 'Zeile löschen',
  'No template variables yet.': 'Noch keine Variablen in der Vorlage.',
  'No color': 'Keine Farbe',
  'TEMPLATE PALETTE': 'FARBEN DER VORLAGE',
  'THEME COLORS': 'DESIGNFARBEN',
  'STANDARD COLORS': 'STANDARDFARBEN',
  'Nothing to preview': 'Nichts für die Vorschau',
  'The preview data comes from the host app and is read-only':
      'Die Daten der Vorschau kommen aus der App und lassen sich nicht ändern',
  'JSON data must be an object or an array of objects':
      'JSON-Daten müssen ein Objekt oder eine Liste von Objekten sein',
  'Supplied by the host app (read-only)': 'Aus der App (nur lesen)',
  'Saved with the report': 'Mit dem Bericht gespeichert',
  'Generated from the layout; edits save it with the report':
      'Aus dem Entwurf erzeugt; eine Änderung speichert sie mit dem Bericht',
  'No single-value fields. Add one with "+ Field".':
      'Keine Felder mit einem einzelnen Wert. Fügen Sie eines mit „+ Feld“ hinzu.',
  'The host data has no rows for this table.':
      'Die Daten der App haben keine Zeilen für diese Tabelle.',
  'Select a single element to rename it':
      'Wählen Sie ein einzelnes Element aus, um es umzubenennen',
  'saved in the .qrep': 'in der .qrep-Datei gespeichert',
  'No matching fonts': 'Keine passenden Schriften',
  'Point': 'Punkt',
  'Remove band': 'Bereich entfernen',
  'ReportHeader': 'Berichtskopf',
  'PageHeader': 'Seitenkopf',
  'GroupHeader': 'Gruppenkopf',
  'GroupFooter': 'Gruppenfuß',
  'PageFooter': 'Seitenfuß',
  'ReportSummary': 'Berichtsende',
  'calculated': 'berechnet',
  'read-only': 'nur lesen',
  'host data (read-only)': 'Daten der App (nur lesen)',
  'Export failed': 'Export fehlgeschlagen',
  'Print': 'Drucken',
  'Print with preview data (Ctrl+P)':
      'Mit den Daten der Vorschau drucken (Strg+P)',
  'Preparing to print': 'Druck wird vorbereitet',
  'Print failed': 'Drucken fehlgeschlagen',
  'Distribute horizontally': 'Horizontal verteilen',
  'Distribute vertically': 'Vertikal verteilen',
  'DATA': 'DATEN',
  'Field Explorer': 'Feldübersicht',
  'Database Fields': 'Felder der Datenbank',
  '+ Formula': '+ Formel',
  'Add a table before a formula field':
      'Fügen Sie vor einem Formelfeld eine Tabelle hinzu',
  '+ Field': '+ Feld',
  '+ Row': '+ Zeile',
  '+ Column': '+ Spalte',
  'ƒx Column': 'ƒx Spalte',
  'Import…': 'Importieren …',
  'host data · read-only': 'Daten der App · nur lesen',
  'sample data': 'Beispieldaten',
  'generated': 'erzeugt',
  'This table has no columns yet. Add a column or import a CSV or JSON file.':
      'Diese Tabelle hat noch keine Spalten. Fügen Sie eine hinzu oder importieren Sie eine CSV- oder JSON-Datei.',
  'No rows yet. Add a row with "+ Row" or import a CSV / JSON file.':
      'Noch keine Zeilen. Fügen Sie eine mit „+ Zeile“ hinzu oder importieren Sie eine CSV- oder JSON-Datei.',
  'Report data explorer': 'Daten des Berichts',
  'Collapse': 'Einklappen',
  'Expand': 'Ausklappen',
  'Increase': 'Erhöhen',
  'Decrease': 'Verringern',
  'Pick a color': 'Farbe wählen',
  'Suggestions': 'Vorschläge',
  // Labels added with the German texts.
  'Margin': 'Rand',
  'Horizontal bar': 'Balken',
  'Stacked bar': 'Säulen, gestapelt',
  'Avg': 'Durchschnitt',
  'First': 'Erster',
  'Last': 'Letzter',
  'Top margin': 'Oberer Rand',
  'Bottom margin': 'Unterer Rand',
  'Left margin': 'Linker Rand',
  'Right margin': 'Rechter Rand',
  'name=#RRGGBB': 'Name=#RRGGBB',
  '+ New table': '+ Neue Tabelle',
  'No embedded images': 'Keine eingebetteten Bilder',
  'Section': 'Abschnitt',
  'Another detail table, with its own data set.':
      'Eine weitere Detailtabelle mit eigener Datenmenge.',
  'Crosstab': 'Kreuztabelle',
  'Rows by one field, columns by another, with a total.':
      'Zeilen nach einem Feld, Spalten nach einem anderen, mit Summe.',
  'Subreport': 'Unterbericht',
  'A .docx or .rtf printed with its own formatting, over the pages it needs.':
      'Eine .docx- oder .rtf-Datei mit ihrer eigenen Formatierung, über so viele Seiten wie nötig.',
  'Embedded document name, or {{expression}} with a .docx or RTF':
      'Name eines eingebetteten Dokuments oder {{Ausdruck}} mit einer .docx oder RTF',
  'Import Word document…':
      'Word-Dokument importieren …',
  'Replace Word document…':
      'Word-Dokument ersetzen …',
  'The chosen file is not a Word document (.docx or .rtf)':
      'Die gewählte Datei ist kein Word-Dokument (.docx oder .rtf)',
  'A child template stored in the same report file.':
      'Eine weitere Vorlage in derselben Datei.',
  'Row field': 'Zeilenfeld',
  'Column field': 'Spaltenfeld',
  'Value field': 'Wertfeld',
  'Max columns': 'Max. Spalten',
  'Template': 'Vorlage',
  'Bold Italic': 'Fett kursiv',
  'No bands yet. Right-click the page to add a band.':
      'Noch keine Bereiche. Klicken Sie mit der rechten Maustaste auf die Seite, um einen hinzuzufügen.',
  'Report designer canvas': 'Zeichenfläche des Berichts',
  'Report preview': 'Vorschau des Berichts',
  // Bundled templates.
  'Sales': 'Verkauf',
  'Finance': 'Finanzen',
  'Inventory': 'Lager',
  'Analytics': 'Auswertung',
  'Human resources': 'Personal',
  'Sales order': 'Kundenauftrag',
  'VAT sales invoice': 'Rechnung mit Umsatzsteuer',
  'Commercial invoice': 'Handelsrechnung',
  'Product catalog': 'Produktkatalog',
  'Customer account statement': 'Kontoauszug für Kunden',
  'Receipt voucher': 'Quittung',
  'Inventory status': 'Lagerbestand',
  'Sales performance dashboard': 'Verkaufszahlen im Überblick',
  'Chart gallery': 'Alle Diagramme',
  'Certificate of appreciation': 'Dankesurkunde',
  'Class certificates': 'Urkunden für eine Klasse',
  'Sales order that asks for the customer, purchase order, and delivery date, then prints a rich confirmation, an italic note, an EAN-13 code, a nested delivery schedule, the item table, and a branch crosstab.':
      'Fragt nach Kunde, Bestellnummer und Liefertermin und druckt eine Bestätigung mit Hinweis, EAN-13-Code, Lieferplan, Positionen und einer Kreuztabelle der Filialen.',
  'Tax invoice with logo, seller and customer blocks, QR code, item table, discount and VAT totals, amount in words, stamp and signature.':
      'Rechnung mit Logo, Verkäufer und Kunde, QR-Code, Positionen, Rabatt und Umsatzsteuer, Betrag in Worten, Stempel und Unterschrift.',
  'Modern invoice with logo, bill-to / ship-to, Code 128 invoice barcode, tax and shipping totals, and payment details.':
      'Moderne Rechnung mit Logo, Rechnungs- und Lieferadresse, Barcode (Code 128), Steuer, Versand und Angaben zur Zahlung.',
  'Price list with a product photo per row (saved in the report), grouped by category, with stock status and terms.':
      'Preisliste mit einem Foto je Produkt (im Bericht gespeichert), nach Kategorien gruppiert, mit Bestand und Bedingungen.',
  'Debit / credit / running balance table with totals, balance summary cards, closing balance in words, and a balance trend chart.':
      'Soll, Haben und laufender Saldo mit Summen, Übersicht, Endsaldo in Worten und einem Diagramm des Verlaufs.',
  'A5 landscape receipt voucher: logo, amount box, received-from, amount in words, payment method, stamp, and three signatures.':
      'Quittung in A5 quer: Logo, Betrag, erhalten von, Betrag in Worten, Zahlungsart, Stempel und drei Unterschriften.',
  'Stock KPIs, top items by value, value share by category, then items grouped by category with reorder status and subtotals.':
      'Kennzahlen zum Lager, wertvollste Artikel, Anteil je Kategorie, dann die Artikel nach Kategorien mit Nachbestellung und Zwischensummen.',
  'KPI cards, revenue-vs-target bars, category donut, orders trend, region ranking, then order details grouped by region.':
      'Kennzahlen, Umsatz und Ziel, Anteil der Kategorien, Verlauf der Aufträge, Rangliste der Regionen, dann die Aufträge nach Regionen.',
  'Every chart type, then a world shape map colored from a separate countries table (ISO code and revenue).':
      'Alle Arten von Diagrammen und eine Weltkarte, gefärbt nach einer eigenen Tabelle der Länder (ISO-Code und Umsatz).',
  'A4 landscape certificate with logo, gold seal, stamp, and signature saved in the report.':
      'Urkunde in A4 quer; Logo, goldenes Siegel, Stempel und Unterschrift sind im Bericht gespeichert.',
  'One A4 landscape certificate per row of the students table. Preview and PDF export print a page for every student.':
      'Eine Urkunde in A4 quer für jede Zeile der Tabelle mit den Schülern. Vorschau und PDF enthalten für jeden eine Seite.',
  // Messages with values: {0} stays as it is, {0:t} is translated.
  'Loaded "{0}"': '„{0}“ geladen',
  'Exporting {0}…': '{0} wird exportiert …',
  'Exported {0} ({1})': '{0} exportiert ({1})',
  'Page {0} of {1}': 'Seite {0} von {1}',
  '{0} warning: {1:m}': '{0} Warnung: {1:m}',
  '{0} warnings: {1:m}': '{0} Warnungen: {1:m}',
  'Delete row {0}': 'Zeile {0} löschen',
  'Rename column "{0}"': 'Spalte „{0}“ umbenennen',
  'Fonts unavailable: {0:m}': 'Schriften nicht verfügbar: {0:m}',
  'Could not load {0}: {1:m}': '{0} ließ sich nicht laden: {1:m}',
  'Could not embed {0}: {1:m}': '{0} ließ sich nicht einbetten: {1:m}',
  'Embedded {0}': '{0} eingebettet',
  '{0} has no regular or bold TrueType face':
      '{0} hat keinen normalen oder fetten TrueType-Schnitt',
  'Invalid JSON: {0}': 'Ungültiges JSON: {0}',
  'Imported 1 row into {0}': '1 Zeile in {0} importiert',
  'Imported {0} rows into {1}': '{0} Zeilen in {1} importiert',
  'Another variable is already named "{0}"':
      'Eine andere Variable heißt schon „{0}“',
  'Another element is already named "{0}"':
      'Ein anderes Element heißt schon „{0}“',
  'A {0:t} named "{1}" already exists': 'Den Namen „{1}“ gibt es schon ({0:t})',
  '"{0}" already exists': '„{0}“ gibt es schon',
  '"{0}" is calculated: edit its formula instead':
      '„{0}“ wird berechnet: Bearbeiten Sie die Formel',
  '"{0}" clashes with "{1}": a name cannot be both a variable and a folder':
      '„{0}“ und „{1}“ gehen nicht zugleich: Ein Name kann nicht Variable und Ordner sein',
  '"{0}" is not a valid name: use letters, digits and _, and dots for folders (stats.sum)':
      '„{0}“ geht als Name nicht: Erlaubt sind Buchstaben, Ziffern und _, dazu Punkte für Ordner (stats.sum)',
  '"{0}" is not a valid name: start with a letter or _, then use letters, digits or _':
      '„{0}“ geht als Name nicht: zuerst ein Buchstabe oder _, dann Buchstaben, Ziffern oder _',
  '"{0}" is not a valid {1:t} name: start with a letter or _, then use letters, digits or _':
      '„{0}“ geht als Name nicht ({1:t}): zuerst ein Buchstabe oder _, dann Buchstaben, Ziffern oder _',
  '"{0}" is not a valid {1:t} name: use letters, digits or _, with dots between levels (customer.name)':
      '„{0}“ geht als Name nicht ({1:t}): Erlaubt sind Buchstaben, Ziffern und _, mit Punkten zwischen den Ebenen (customer.name)',
  '"{0}" is not a valid {1:t}': '„{0}“ ist kein gültiger Wert ({1:t})',
  // Problems of a report, its files and its fonts.
  'Unknown function {0}()': 'Unbekannte Funktion {0}()',
  '{0}() needs an argument': '{0}() braucht ein Argument',
  '{0}() takes one argument': '{0}() nimmt genau ein Argument',
  '{0}() expects {1} argument(s), got {2}':
      '{0}() erwartet Argumente: {1}, vorhanden: {2}',
  'Unexpected character "{0}"': 'Unerwartetes Zeichen „{0}“',
  'Unexpected "{0}"': '„{0}“ ist hier nicht erwartet',
  'Expected "{0}" but found "end"': '„{0}“ fehlt am Ende',
  'Expected "{0}" but found "{1}"': '„{0}“ erwartet, aber „{1}“ gefunden',
  'Element name "{0}" is used more than once':
      'Der Elementname „{0}“ kommt mehrmals vor',
  'No element named "{0}"': 'Es gibt kein Element „{0}“',
  'No font registered: only WinAnsi Latin text is drawn (Helvetica)':
      'Keine Schrift eingebunden: Nur lateinischer Text (WinAnsi) wird gezeichnet (Helvetica)',
  'Malformed XML: {0}': 'Fehlerhaftes XML: {0}',
  'Invalid boolean {0}="{1}"': 'Kein Wahrheitswert: {0}="{1}"',
  'Invalid length {0}="{1}"': 'Ungültige Länge: {0}="{1}"',
  'Invalid number {0}="{1}"': 'Ungültige Zahl: {0}="{1}"',
  'Invalid color {0}="{1}"': 'Ungültige Farbe: {0}="{1}"',
  'Invalid {0}="{1}" (expected {2})': 'Ungültig: {0}="{1}" (möglich: {2})',
  'Unknown pageSize="{0}"': 'Unbekannte Seitengröße pageSize="{0}"',
  'Unknown variable type "{0}" (using text)':
      'Unbekannter Variablentyp „{0}“ (gilt als Text)',
  'Unknown data type "{0}" (using text)':
      'Unbekannter Datentyp „{0}“ (gilt als Text)',
  '"{0}" and "{1}" clash: a name cannot be both a variable and a folder':
      '„{0}“ und „{1}“ gehen nicht zugleich: Ein Name kann nicht zugleich Variable und Ordner sein',
  'Variable names are letters, digits and _, optionally grouped with dots (stats.sum)':
      'Namen von Variablen bestehen aus Buchstaben, Ziffern und _, auf Wunsch mit Punkten gruppiert (stats.sum)',
  'Ignored outside a data section':
      'Außerhalb eines Datenabschnitts ohne Wirkung',
  'Section has no Detail band': 'Der Abschnitt hat kein Detailband',
  'Subreport needs a template name':
      'Dem Unterbericht fehlt der Name der Vorlage',
  'Duplicate {0:t} band': 'Dieses Band gibt es doppelt: {0:t}',
  'Unknown element <{0}>': 'Unbekanntes Element <{0}>',
  'Unknown element type "{0}"': 'Unbekannter Elementtyp „{0}“',
  'Unknown attribute "{0}" kept as-is':
      'Das unbekannte Attribut „{0}“ bleibt, wie es ist',
  'RowTemplate has {0} cells for {1} columns':
      'Zellen der Zeilenvorlage: {0}, Spalten: {1}',
  'Unknown color "{0}" (not a palette name or #hex)':
      'Unbekannte Farbe „{0}“ (weder Name der Palette noch #hex)',
  'Variable {0}: {1:m}': 'Variable {0}: {1:m}',
  'Crosstab kept {0} of {1} columns':
      'Die Kreuztabelle zeigt {0} von {1} Spalten',
  'Missing subreport "{0}"': 'Der Unterbericht „{0}“ fehlt',
  'Subreport "{0}" refers to itself':
      'Der Unterbericht „{0}“ verweist auf sich selbst',
  'Subreport "{0}" has errors': 'Der Unterbericht „{0}“ hat Fehler',
  'Subreport "{0}" is taller than one page':
      'Der Unterbericht „{0}“ ist höher als eine Seite',
  'Subreport "{0}" failed: {1:m}': 'Der Unterbericht „{0}“ ging nicht: {1:m}',
  'Image {0:e}: unsupported format (PNG/JPEG only)':
      '{0:e}: Dieses Bildformat geht nicht (nur PNG und JPEG)',
  'Image {0:e}: source "{1}" not found': '{0:e}: Das Bild „{1}“ fehlt',
  'Barcode {0:e}: {1:m}': '{0:e}: {1:m}',
  'Chart {0:e} was scaled to the page ({1} pt)':
      '{0:e}: auf die Seite verkleinert ({1} pt)',
  'Cannot spell {0}': '{0} lässt sich nicht in Worten schreiben',
  'Unknown currency "{0}"': 'Unbekannte Währung „{0}“',
  'Amount {0} is out of range': 'Der Betrag {0} liegt außerhalb des Bereichs',
  'Invalid length "{0}"': 'Ungültige Länge „{0}“',
  'Unknown length unit "{0}" in "{1}"':
      'Unbekannte Längeneinheit „{0}“ in „{1}“',
  'Font file is truncated': 'Die Schriftdatei ist unvollständig',
  'Font collections (.ttc) are not supported; use a single .ttf':
      'Schriftsammlungen (.ttc) gehen nicht; nehmen Sie eine einzelne .ttf',
  'CFF/OpenType outlines (.otf) cannot be embedded; use a TrueType .ttf':
      'Schriften mit CFF-Umrissen (.otf) lassen sich nicht einbetten; nehmen Sie eine TrueType-Schrift (.ttf)',
  'Font has no TrueType outlines (glyf); use a TrueType .ttf':
      'Die Schrift hat keine TrueType-Umrisse (glyf); nehmen Sie eine TrueType-Schrift (.ttf)',
  'Not a TrueType font': 'Keine TrueType-Schrift',
  'Damaged font table directory':
      'Das Verzeichnis der Schriftdatei ist beschädigt',
  'The font license forbids embedding (restricted fsType)':
      'Die Lizenz der Schrift verbietet das Einbetten (fsType)',
  'Font has no name table': 'Der Schrift fehlt die Namenstabelle',
  'Font has no family name': 'Der Schrift fehlt der Familienname',
  'JSON data must be an object': 'Die JSON-Daten müssen ein Objekt sein',
  'Empty data path': 'Der Datenpfad ist leer',
  'Unterminated quoted CSV cell':
      'In der CSV-Datei ist ein Anführungszeichen nicht geschlossen',
  'CSV has no header row': 'Der CSV-Datei fehlt die Kopfzeile',
  'Not a .qrep package or UTF-8 XML': 'Weder ein .qrep-Paket noch XML in UTF-8',
  'Damaged .qrep archive: {0}': 'Das .qrep-Archiv ist beschädigt: {0}',
  'Missing {0}': '{0} fehlt',
  '{0} exceeds {1} MB': '{0} ist größer als {1} MB',
  '{0} is not UTF-8': '{0} ist nicht UTF-8',
  '{0} is not PNG or JPEG': '{0} ist weder PNG noch JPEG',
  '{0} is not a shape layer': '{0} ist keine Kartenebene',
  'Not a shape layer': 'Keine Kartenebene',
  'Truncated shape layer': 'Die Kartenebene ist unvollständig',
  'Unknown shape layer version {0}': 'Unbekannte Fassung der Kartenebene: {0}',
  'Not a shapefile': 'Kein Shapefile',
  'The shapefile has no polygons': 'Das Shapefile hat keine Flächen',
  'Invalid GeoJSON: {0}': 'Ungültiges GeoJSON: {0}',
  'GeoJSON must be an object': 'GeoJSON muss ein Objekt sein',
  'The GeoJSON has no polygons': 'Das GeoJSON hat keine Flächen',
  'The .dbf file is too small': 'Die .dbf-Datei ist zu klein',
  'Expected a JSON object': 'Ein JSON-Objekt wird erwartet',
  'Script': 'Skript',
  'Before print': 'Vor dem Druck',
  'After print': 'Nach dem Druck',
  'Report script': 'Berichtsskript',
  'Base report':
      'Basisbericht',
  'Inherits from':
      'Erbt von',
  'Changed here':
      'Hier geändert',
  'Reset to base':
      'Auf Basis zurücksetzen',
  'Detach from base':
      'Von der Basis lösen',
  'Elements of the base report cannot be deleted; hide them with Visible when: false':
      'Elemente des Basisberichts lassen sich nicht löschen; „Sichtbar wenn: false“ blendet sie aus',
  'Bands of the base report cannot be removed':
      'Bänder des Basisberichts lassen sich nicht entfernen',
  'Elements of the base report cannot be renamed':
      'Elemente des Basisberichts lassen sich nicht umbenennen',
  'Base reports inherit from each other: {0}':
      'Basisberichte erben voneinander: {0}',
  'Base report "{0}" is missing; its last copy is used':
      'Der Basisbericht „{0}“ fehlt; seine letzte Kopie wird verwendet',
  'Base report "{0}" is damaged; its last copy is used: {1:m}':
      'Der Basisbericht „{0}“ ist beschädigt; seine letzte Kopie wird verwendet: {1:m}',
  'The report has errors; its base "{0}" was not updated':
      'Der Bericht hat Fehler; seine Basis „{0}“ wurde nicht aktualisiert',
  'The report keeps its own file "{0}" instead of the base':
      'Der Bericht behält seine eigene Datei „{0}“ statt der Basis',
  'Element "{0}" is now "{1}", because the base has that name':
      'Das Element „{0}“ heißt jetzt „{1}“, weil die Basis den Namen verwendet',
  'SQL query':
      'SQL-Abfrage',
  'Connection':
      'Verbindung',
  'Parameters':
      'Parameter',
  'Run query':
      'Abfrage ausführen',
  '+ New SQL table': '+ Neue SQL-Tabelle',
  'Edit SQL': 'SQL bearbeiten',
  'Unknown language "{0}" for dates: use {1}':
      'Unbekannte Sprache „{0}“ für Datumsangaben: {1} verwenden',
  'Rotation can be 0, 90, 180 or 270; using {0}':
      'Die Drehung kann 0, 90, 180 oder 270 sein; {0} wird verwendet',
  'A turned text cannot be filled in; it prints as text':
      'Ein gedrehter Text kann nicht ausgefüllt werden; er wird als Text gedruckt',
  'Year that the week belongs to':
      'Jahr, zu dem die Woche gehört',
  'Week of the year (ISO 8601)':
      'Kalenderwoche (ISO 8601)',
  'Create table':
      'Tabelle erstellen',
  'Put it on the page':
      'Auf die Seite setzen',
  'For each row of':
      'Für jede Zeile von',
  'None: it runs once':
      'Keine: wird einmal ausgeführt',
  'Its values:':
      'Ihre Werte:',
  'A list cannot print inside the rows of a table. Print those rows with texts, and then drag the list from Fields':
      'Eine Liste kann nicht in den Zeilen einer Tabelle gedruckt werden. Drucken Sie diese Zeilen mit Texten und ziehen Sie die Liste dann aus „Felder“',
  'Print the rows of "{0}" first, and then drag the list from Fields':
      'Drucken Sie zuerst die Zeilen von „{0}“ und ziehen Sie die Liste dann aus „Felder“',
  'Parameter :{0} is not a column of the row, nor a variable of the report':
      'Parameter :{0} ist weder eine Spalte der Zeile noch eine Variable des Berichts',
  '"{0}" has no rows to run the query for':
      '„{0}“ hat keine Zeilen, für die die Abfrage laufen könnte',
  'The query would run more than {0} times':
      'Die Abfrage würde mehr als {0} Mal laufen',
  'Name of the table':
      'Name der Tabelle',
  'The query has changed: run it again to see its rows.':
      'Die Abfrage wurde geändert: Führen Sie sie erneut aus, um die Zeilen zu sehen.',
  'Run the query to see its rows and choose the columns.':
      'Führen Sie die Abfrage aus, um die Zeilen zu sehen und die Spalten zu wählen.',
  'New parameters. The report will ask for them before printing. Give a value to try the query:':
      'Neue Parameter. Der Bericht fragt vor dem Drucken danach. Geben Sie einen Wert an, um die Abfrage zu testen:',
  'Table from a query':
      'Tabelle aus einer Abfrage',
  'Write a SELECT and put its rows on the page':
      'Ein SELECT schreiben und seine Zeilen auf die Seite setzen',
  '+ Table from SQL':
      '+ Tabelle aus SQL',
  'Table from SQL':
      'Tabelle aus SQL',
  'Language of dates':
      'Sprache der Datumsangaben',
  'Rotation':
      'Drehung',
  'Reading data…': 'Daten werden gelesen…',
  'Press "Run query" to see the rows and columns of the query.': 'Drücken Sie „Abfrage ausführen“, um die Zeilen und Spalten zu sehen.',
  'The query gives no rows.': 'Die Abfrage liefert keine Zeilen.',
  'New SQL table':
      'Neue SQL-Tabelle',
  'Rows come from the SQL query':
      'Die Zeilen stammen aus der SQL-Abfrage',
  'Reading data':
      'Daten werden gelesen',
  'The query failed':
      'Die Abfrage ist fehlgeschlagen',
  'Showing the first {0} rows':
      'Die ersten {0} Zeilen werden angezeigt',
  'Only one query can run':
      'Es kann nur eine Abfrage ausgeführt werden',
  'The query is empty':
      'Die Abfrage ist leer',
  'A query starts with SELECT or WITH':
      'Eine Abfrage beginnt mit SELECT oder WITH',
  'Queries can only read data: {0} is not allowed':
      'Abfragen dürfen nur lesen: {0} ist nicht erlaubt',
  'The query has no connection':
      'Die Abfrage hat keine Verbindung',
  'Unknown connection "{0}"':
      'Unbekannte Verbindung „{0}“',
  'Parameter :{0} is not a variable of the report':
      'Der Parameter :{0} ist keine Variable des Berichts',
  'Column "{0}" needs an alias: letters, digits and _':
      'Die Spalte „{0}“ braucht einen Alias: Buchstaben, Ziffern und _',
  'Column "{0}" is there twice':
      'Die Spalte „{0}“ kommt doppelt vor',
  'Dialog':
      'Dialog',
  'What the report asks before it prints':
      'Was der Bericht vor dem Druck fragt',
  'Dialog before printing':
      'Dialog vor dem Druck',
  'What the report asks before it prints. Each answer is a variable that texts, conditions and scripts can use.':
      'Was der Bericht vor dem Druck fragt. Jede Antwort ist eine Variable, die Texte, Bedingungen und Skripte verwenden können.',
  'Add a question':
      'Frage hinzufügen',
  'Questions':
      'Fragen',
  'Not asked':
      'Nicht gefragt',
  'They keep their value. Tick one to ask for it.':
      'Sie behalten ihren Wert. Ankreuzen, um danach zu fragen.',
  'Title of the dialog':
      'Titel des Dialogs',
  'Try it':
      'Ausprobieren',
  'The report asks nothing, so it prints without a dialog. Add a question on the left.':
      'Der Bericht fragt nichts und druckt ohne Dialog. Fügen Sie links eine Frage hinzu.',
  'Yes / no':
      'Ja / Nein',
  'Choose one':
      'Eines auswählen',
  'Choose several':
      'Mehrere auswählen',
  'Question':
      'Frage',
  'Answers to choose from':
      'Antworten zur Auswahl',
  'I write them':
      'Selbst eingeben',
  'From the data of the report':
      'Aus den Daten des Berichts',
  'Only those of':
      'Nur die von',
  '(all)':
      '(alle)',
  'Answers, one per line':
      'Antworten, eine pro Zeile',
  'With value=text, the report gets the value and the user sees the text.':
      'Bei Wert=Text erhält der Bericht den Wert, und der Benutzer sieht den Text.',
  'Ticked at first':
      'Anfangs angekreuzt',
  'First value':
      'Anfangswert',
  'today, a date as 2026-12-31, or nothing':
      'today, ein Datum wie 2026-12-31 oder nichts',
  'Separate the values with ;':
      'Werte mit ; trennen',
  'It cannot be empty':
      'Darf nicht leer sein',
  'Half of the width':
      'Halbe Breite',
  'Title above it':
      'Überschrift darüber',
  'How to use the answer':
      'So wird die Antwort verwendet',
  'Write it in "Visible when" of a text or a band, or in a script.':
      'Bei „Sichtbar wenn“ eines Textes oder Bandes oder in ein Skript schreiben.',
  'Write it in a text. In a condition or a script, without the braces.':
      'In einen Text schreiben. In Bedingungen und Skripten ohne die Klammern.',
  'Delete question':
      'Frage löschen',
  'The report uses it, so it cannot be deleted. It can stop being asked.':
      'Der Bericht verwendet sie, daher kann sie nicht gelöscht werden. Das Fragen lässt sich abschalten.',
};
