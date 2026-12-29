# Writing in Arabic, Hebrew, Greek and related scripts

The commands are in the group **Scripts** of the Insert tab in Studio. Sheets
and slides have the keyboard, documents all of them. Everything runs on the
device.

## Keyboard

Ctrl+Shift+K (Command+Shift+K on a Mac) opens the keyboard below the document.
The globe at the left end of its bar chooses the layout, which is remembered;
the space bar shows its name.

In Mail, Calendar, Tasks, Contacts and Notes the keyboard button in the title
bar opens it, and in a message the one among its tools. It stands below the
whole window there, so that messages and other dialogs move up. These pages have
no status bar: the computer's keys write the layout only while the keyboard is
shown.

| Script | Layouts |
|---|---|
| Arabic | Arabic, Persian (ISIRI 9147), Urdu, Ottoman Turkish |
| Hebrew | Standard (SI 1452), by sound, Biblical with cantillation (Tiro, SIL) |
| Greek | Polytonic with dead keys, Beta Code |
| Syriac, Coptic | Syriac, Syriac by sound, Coptic |

- **Use on my keyboard**, the keyboard icon beside the globe, makes the
  computer's keys write the layout. The place
  of a key counts, not its print; the small signs on the screen are those of a
  US keyboard. Shortcuts keep working. The status bar shows the layout while
  this is on. It is off after a restart.
- The other icons are a sign each and stand for the letters, vowels, accents,
  punctuation and so on. Names appear on pointing at them. A mark goes on the
  letter before the caret.

### Arabic in Latin letters

Choose this layout; it uses the computer's keys at once. Type Arabic as it sounds:
`mar7aba`, `marhaba`, `inshallah`. A space or a punctuation mark writes the
likeliest spelling; tap another to replace it. Escape gives the Latin letters
back. Words in capitals stay as they are.

The first spelling was right for 65 % of 46 words from chat messages that the
rules had not seen, and among the first three for 76 %.

## Add, remove and convert

These commands work on the selection, or on the whole text if nothing is
selected. Conversions need a selection. Each is one undo step. Track changes
must be off, since every sign would become a change of its own.

- **Hebrew points**: "known words only" leaves words bare that the lexicon
  lacks, such as names and loan words. "All words" guesses them too. A third
  command writes only dagesh, mappiq and the dots of shin and sin.
- **Greek accents**: for texts without punctuation there is a command that writes
  acutes only, as nothing tells there which words stand before a pause.
- **Arabic vowel signs**: with or without case endings. The rules are those of
  the font Tashkeel Kitab and fit standard Arabic. Case endings are what goes
  wrong most often.
- **Find wrong marks** looks at the marks that a text already has, in all three
  scripts at once, and lists the words where they cannot be right. It says why and
  offers corrections; you decide. It cannot notice a wrong mark that would be
  possible, and it lists some foreign names wrongly.
  - *Greek*: a circumflex on ε, an accent too far from the end, a missing
    breathing, an acute where a grave belongs. In printed editions it lists about
    two words in a thousand, among them many misprints, but also editors' habits
    such as a grave before a comma.
  - *Hebrew*: a shin without its dot, a letter with two vowels or none, a dagesh
    in ח, no dagesh after the article or at the start of a word that needs one, a
    word without points among pointed ones. It leaves old spellings such as `שָׁלשׁ`,
    signs of cantillation and the divine name alone, and does nothing if fewer
    than half of the words have points. In the Hebrew Bible it lists one word in
    two thousand.
  - *Arabic*: two vowels on a letter, tanwin after the article, a sun letter
    without shadda, a noun with the article that has no kasra after a preposition,
    a damma after لَمْ. Missing signs are no mistake, so it works in texts with
    signs in part. It finds few of the wrong vowels, as most make another possible
    word. It leaves words with Persian or Urdu letters alone.
- **By a language model**: Arabic vowel signs, points for modern Hebrew, and Greek
  accents. The first two models are right more often than the rules: in news 89 of 100 Arabic words
  instead of 75, in modern texts 91 of 100 Hebrew words instead of 77 to 84. The
  first use asks to download 7 MB for Arabic, 15 MB for Hebrew or 12 MB for Greek; after that no
  connection is needed. A page takes a few seconds, and a long text can be
  cancelled. For Greek the model is right as often as the
  rules, 92 of 100 words. For the Bible and rabbinic texts use the rules. See the [comparison](../packages/crisp_marker/README.md#models-or-rules).
  Before the marks enter the text, Studio lists the words where the model is not
  sure, each with up to three readings to choose from. In the test texts that was one
  word in six to eleven, and [59 to 77 % of all wrong words](../packages/crisp_marker/README.md#doubtful-words)
  were among them. The rest still needs reading.

Rules see the words around, not the meaning. Check the result; the
[benchmarks](https://github.com/CrispStrobe/crisp-diacritics) tell how often
Hebrew and Greek are right.

## Find words however they are marked

Find (Ctrl+F) takes letters without marks for all their forms: `שלום` finds
`שָׁלוֹם`, `λογος` finds `λόγος` and `ΛΌΓΟΣ`, `كتاب` finds `كِتَابٌ` and `كتـاب`. Marks that you
type must be there: `שָׁ` does not find `שִׁ`. A grave counts as an acute, and the
Persian ی and ک as ي and ك. This also holds for replacing, in documents, sheets
and slides. **Match points and accents exactly**, under **More**, turns it off.
Accents on Latin letters always count: `schon` does not find `schön`.

The search in a PDF leaves the marks aside in the text and in the query. It also
finds `finden` where a ligature is printed, and `ist` where it has a long s.

The searches in Notes, Tasks, Contacts and Calendar, in tracked changes and in
the outline, form fields and layers of a PDF take marks as Find does. Those in
Mail and its archive leave the marks aside altogether, in the query, too, and so
do mail rules. Mail that was stored before is included: the first search for
such a word brings the index up to date, which can take a moment.

Quotation marks, apostrophes, spaces and hyphens of a keyboard also find the
typographic ones: `don't` finds `don’t`, `צה"ל` finds `צה״ל`, `כל-העם` finds `כל־העם`.
A search for a quotation mark alone finds just that one, so that one kind can be
replaced with another.

## Sort words

Tables, sheets, notes, contacts, mail folders and lists of mail are sorted as in
a dictionary: `Österreich` stands after `Ostern`, `ἀρχή` before `βίος`, and a word
with vowel signs beside the same word without. The Persian letters have their
places in the Arabic alphabet, and the ʿ and ʾ of transliterations do not count.
Languages that put letters with marks at the end of the alphabet, such as
Swedish, have no order of their own.

## Quotation marks

Typing `"` or `'` in a document gives the quotation marks of the language set for
its spelling, such as „German“, «Greek» or ”Hebrew”. An apostrophe within or
after a word stays one. In a Hebrew word, `'` becomes a geresh, and `"` before
the last letter gershayim (`צה״ל`), whatever the language of the document.

## Small and capital letters

**Home > Change case** writes the selected text, or the word at the caret, in
capitals, in small letters, or with a capital at the beginning of each word or
sentence. `Shift+F3` goes through the first three. Greek capitals lose their
accents and breathings, as in print: `λόγος` becomes `ΛΟΓΟΣ`, and `ΛΟΓΟΣ` becomes
`λογος` with the ς at its end. Changing the case again right away brings the
accents back. `ß` becomes `ẞ`, so that it can become `ß` again. While changes are
tracked, the case of letters cannot be changed.

## Fonts that show more than the text says

[Tashkeel Kitab](https://github.com/ieasybooks/tashkeel-kitab) shows vowel signs,
[Poetry Kitab](https://github.com/ieasybooks/poetry-kitab) names the metre of a
classical verse that has all its vowel signs, and calls anything else broken.
Both work on the screen only. The text stays as it is, so other programs and
exported PDF files do not have the signs. To have them in the text, use **Arabic
vowel signs**.
