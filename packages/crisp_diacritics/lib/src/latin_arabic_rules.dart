/// What Latin letters and digits stand for in Arabic, and how unlikely each
/// reading is: a cost near the negative logarithm of its probability.
library;

/// Weight of the frequency of a word against the fit of its letters.
const frequencyWeight = 0.5;

/// A word that is not in the list costs this much more than its letters.
const spelledCost = 6.5;

/// When spelling without the list, leaving out a vowel costs this much more.
const guessedOmissionCost = 0.35;

const arabicPunctuation = {',': '،', ';': '؛', '?': '؟'};

/// Readings of Latin units: `letters:cost`, with `-` for nothing. The three
/// lists hold for the start, the middle and the end of a word; `=` takes over
/// the list before.
const _units = <String, (String, String, String)>{
  // Vowels
  'a': ('أ:.6 ا:.7 ع:1.7 آ:2 إ:3', '-:.75 ا:.8 ع:3.2 أ:2.6 ى:4 آ:4', 'ا:.8 ة:.7 ى:1.3 ه:2.2 اء:2.4 -:2.8 أ:3 ع:3.2'),
  'e': ('ا:.8 إ:.7 أ:1.4 ع:1.9 ي:3', '-:.55 ي:1.3 ا:2.4 ع:3.4 إ:4 ئ:3.4', 'ة:.9 ه:1.4 ي:1.6 -:1.8 ا:2.4 ى:2.4'),
  'i': ('إ:.6 ا:.8 ع:1.7 ي:2.6 أ:2.6', '-:.6 ي:.95 ئ:3 ع:3.6 إ:4', 'ي:.25 ى:2 -:2.4 ة:3.4 ئ:3.4'),
  'o': ('أ:.6 ا:1 ع:1.6 و:2.6', '-:.8 و:.8 ا:3 ع:3.6 ؤ:3.4', 'و:.7 ه:.9 وا:1.4 -:2.6 ة:3.6'),
  'u': ('أ:.6 ا:1 ع:1.7 و:2.8 ي:4', '-:.6 و:.95 ع:3.6 ؤ:3.2', 'و:.5 وا:1.1 ه:1.8 -:2.2'),
  'aa': ('آ:.6 ا:1 أ:1.2 عا:2', 'ا:.1 آ:2.6 عا:3 أ:3 اع:3.4 ع:3.2', 'ا:.4 اء:.9 ى:1 اه:3 اع:3.2'),
  'aaa': ('آ:.6 ا:1', 'ا:.2 آ:2', 'ا:.4 اء:.8 ى:1.2'),
  'ee': ('إي:.8 ي:1.6 عي:2', 'ي:.1 يي:2.6 ئي:2.6 عي:3.2', 'ي:.15 ئ:3 يء:3'),
  'ii': ('إي:.8 ي:1.6', 'ي:.1 يي:2.4', 'ي:.15'),
  'ie': ('إي:1 ي:1.6', 'ي:.5 ا:3.4 ئ:2.6', 'ي:.7 ية:.7 يه:1.6'),
  'oo': ('أو:.7 و:1.6 عو:2.2', 'و:.1 وو:2.6 ؤو:2.6 -:3.4', 'و:.3 وا:.8 ه:3'),
  'uu': ('أو:.7 و:1.6', 'و:.1 وو:2.6', 'و:.3 وا:.8'),
  'ou': ('أو:.6 و:1.6 أ:1.6 عو:2.2', 'و:.3 -:1.3 ؤ:2.8 ؤو:2.8', 'وا:.5 و:.6 ه:2.4'),
  'ow': ('أو:.6 و:1.6', 'و:.3 او:2', 'و:.5 وا:.8'),
  'au': ('أو:.5 او:1.2', 'و:.4 او:1.2 أو:2', 'و:.6 او:1'),
  'aw': ('أو:.5 او:1.2 عو:2.4', 'و:.3 او:1.1 أو:2.2', 'و:.4 او:.8 وا:1.2'),
  'ai': ('أي:.6 اي:.9 عي:2 إي:2.4', 'ي:.4 اي:1.2 ائ:1.4 أي:2.4 عي:3', 'ي:.6 اي:.7 أي:1.2 اء:2.6'),
  'ay': ('أي:.6 اي:.9 عي:2', 'ي:.35 اي:1 أي:2.4 ائ:2', 'ي:.4 اي:.8 أي:1.2 ية:3'),
  'ei': ('إي:.8 اي:1 عي:1.8', 'ي:.25 اي:2.4 ئ:3', 'ي:.4 يه:2'),
  'ey': ('إي:.8 اي:1 عي:1.8', 'ي:.25 اي:2.4', 'ي:.35 يه:2'),
  'ae': ('آ:1.4 أي:1.4', 'ا:1 ائ:.8 ي:1.4', 'ا:1.2 اء:1.2 اي:1.4'),
  'ah': ('أه:1 اه:1.4 أح:2', 'ه:1 اه:1.2 ح:1.6 اح:1.8', 'ة:.35 اه:1 ه:1.3 ا:1.9 اح:2 ح:2.2 ى:2.6 ها:3'),
  'eh': ('اه:1.4 إه:1.4', 'ه:1 ح:1.6 يه:2', 'ة:.5 ه:.9 يه:1 اه:2.6 ح:2.4'),
  'iya': ('=', 'ية:3 يا:1', 'ية:.3 يا:.9 يه:2'),
  'iyya': ('=', 'يا:1', 'ية:.2 يا:1 يه:2'),
  'eya': ('=', 'يا:1', 'ية:.5 يا:.9 يه:1.8'),
  'ia': ('إيا:1', 'يا:.6 ي:2.4', 'يا:.7 ية:.5 يه:2.2'),
  'an': ('=', '=', 'ا:1.8 ان:.35 ن:.8 اً:4'),
  'en': ('=', '=', 'ين:.8 ن:.6 ا:3.2'),
  'un': ('=', '=', 'ون:.5 ن:.8 -:2.2'),
  'in': ('=', '=', 'ين:.4 ن:.8 -:2.6'),
  'al': ('ال:.05 عل:3', '=', '='),
  'el': ('ال:.05 إل:1.8', '=', '='),
  'il': ('ال:.15 إل:1.6', '=', '='),
  'ul': ('ال:1.4 أل:2', '=', '='),
  // Hamza and ayin
  "'": ('-:.4', '-:.7 ء:1.3 ع:1.2 أ:1.1 ئ:1.2 ؤ:1.6', 'ع:.9 ء:.5 -:1.2 أ:2'),
  '2': ('أ:.4 ا:1.2 إ:1.4 ق:1.4 آ:2', 'أ:.7 ئ:.9 ؤ:1 ق:1.1 ء:1.4 آ:2 ا:2', 'ء:.35 أ:1.2 ق:1 ئ:1.6 ؤ:2'),
  '2a': (
    'أ:.4 آ:1.2 ا:1.2 قا:1.6 ق:1.4',
    'أ:.7 آ:1.2 ئ:1.6 ق:1.6 قا:1.6 ءا:1.6 ئا:2',
    'أ:1 ءة:1 ئة:1.2 قة:1.4 ا:2.4 ى:3',
  ),
  '2aa': ('آ:.3 قا:1.4', 'آ:.6 ئا:1.2 ءا:1 قا:1.4', 'آ:.8 قا:1.6'),
  '2i': ('إ:.3 ا:1.2 قي:2 ق:1.8', 'ئ:.5 ئي:.8 قي:1.6 ق:1.8', 'ئ:.7 ئي:.4 ءي:1.6 قي:1.4'),
  '2e': ('إ:.4 ا:1 أ:1.4 ق:1.8', 'ئ:.7 ق:1.6 ئي:1.6', 'ئة:.8 ءة:1.2 قة:1.6'),
  '2o': ('أ:.4 ا:1.4 ق:1.6 قو:1.6', 'ؤ:.6 ؤو:1.2 ق:1.8 قو:1.4 ئو:1.6', 'ؤ:1 ءو:1.4 قو:1.4'),
  '2u': ('أ:.4 ا:1.4 ق:1.6', 'ؤ:.6 ؤو:1.2 ق:1.8 قو:1.4', 'ؤ:.8 قو:1.4'),
  '2oo': ('أو:.6 قو:1.2', 'ؤو:.6 قو:1.2 ئو:.9 ؤ:1.6', 'قو:1 ؤو:1'),
  '3': ('ع:.05', 'ع:.05', 'ع:.05'),
  "3'": ('غ:.1', 'غ:.1', 'غ:.1'),
  // Consonants
  'b': ('ب:.05', '=', '='),
  'p': ('ب:.2 پ:3', '=', '='),
  't': ('ت:.2 ط:1.4', 'ت:.2 ط:1.4 ة:4', 'ت:.35 ة:1.6 ط:1.4'),
  'th': ('ث:.5 ذ:.9 ظ:2.6 ته:3.4', 'ث:.5 ذ:1 ظ:2.4 ته:2.6', 'ث:.4 ذ:1.2 ظ:2 ته:2'),
  'j': ('ج:.05', '=', '='),
  'g': ('ج:.5 ق:2 غ:1.8 ك:2.6 گ:4', '=', '='),
  'gh': ('غ:.05', '=', '='),
  '7': ('ح:.05', '=', '='),
  "7'": ('خ:.1', '=', '='),
  'kh': ('خ:.08 كه:4.5', '=', '='),
  '5': ('خ:.05', '=', '='),
  'x': ('كس:.8 إكس:1.4 خ:1.6', 'كس:.5 خ:1.6', 'كس:.5'),
  'd': ('د:.2 ض:1.5 ذ:2.4', '=', '='),
  'dh': ('ذ:.6 ض:.9 ظ:1.3 ده:3', '=', '='),
  'r': ('ر:.03', '=', '='),
  'z': ('ز:.4 ذ:1.3 ظ:1.5 ض:3.4', '=', '='),
  's': ('س:.3 ص:1.2 ث:2.6', '=', '='),
  'sh': ('ش:.05 سه:4.5', '=', '='),
  'ch': ('ش:.5 تش:1.2 ك:2 خ:3', '=', '='),
  '\$': ('ش:.1', '=', '='),
  '4': ('ش:1 ذ:1.4', '=', '='),
  '9': ('ص:.6 ق:.9', '=', '='),
  "9'": ('ض:.1', '=', '='),
  '6': ('ط:.05', '=', '='),
  "6'": ('ظ:.1', '=', '='),
  'f': ('ف:.05', '=', '='),
  'ph': ('ف:.3', '=', '='),
  'v': ('ف:.4 ڤ:2.6', '=', '='),
  'q': ('ق:.05 ك:3', '=', '='),
  '8': ('ق:.6 غ:1.2', '=', '='),
  'k': ('ك:.15 ق:2.2 خ:4', '=', '='),
  'c': ('ك:.7 س:1.2 ق:2.4', '=', '='),
  'ck': ('ك:.2', '=', '='),
  'l': ('ل:.03 ال:2', 'ل:.03', '='),
  'm': ('م:.03', '=', '='),
  'n': ('ن:.03', '=', 'ن:.05'),
  'h': ('ه:.5 ح:.7', 'ه:.4 ح:1 -:3.4', 'ه:.5 ح:1.2 ة:1.2'),
  'w': ('و:.05', 'و:.1 ؤ:3', 'و:.2 وا:2'),
  'y': ('ي:.05', 'ي:.15 -:2.6', 'ي:.15 ى:2'),
};

/// Capitals inside or before other capitals mark the emphatic letters.
const _capitals = {'S': 'ص:.2 س:1.2', 'D': 'ض:.2 د:1.2', 'T': 'ط:.2 ت:1.2', 'H': 'ح:.2 ه:1.2', 'Z': 'ظ:.3 ز:1.2'};

/// The letters before which the l of the article is not heard, as they are
/// typed twice: assalam, ennas, eshshams.
const _sunLetters = {
  't': 'ت:.2 ط:1.4', 'th': 'ث:.5 ذ:1', 'd': 'د:.2 ض:1.5', 'dh': 'ذ:.6 ض:1.2 ظ:1.4', 'r': 'ر:.03', //
  'z': 'ز:.4 ذ:1.3 ظ:1.5', 's': 'س:.3 ص:1.2', 'sh': 'ش:.05', 'n': 'ن:.03', '6': 'ط:.05', '9': 'ص:.4',
};

class LatinOption {
  const LatinOption(this.length, this.arabic, this.cost);

  /// How many Latin letters it reads.
  final int length;
  final String arabic;
  final double cost;
}

List<(String, double)> _parse(String list) => [
  for (final item in list.split(' '))
    if (item.split(':') case [final arabic, final cost]) (arabic == '-' ? '' : arabic, double.parse(cost)),
];

/// For each unit the readings at the start, in the middle and at the end.
final Map<String, List<List<(String, double)>>> _table = () {
  final table = {
    for (final MapEntry(:key, value: (start, middle, end)) in _units.entries)
      key: () {
        // Vowel units have no list where another unit serves.
        final lists = <List<(String, double)>>[];
        for (final list in [start, middle, end]) {
          lists.add(list == '=' ? (_isConsonant(key) ? lists.last : const []) : _parse(list));
        }
        return lists;
      }(),
  };
  // A doubled consonant is one letter; two are rarely meant.
  for (final key in [...table.keys]) {
    if (!_isConsonant(key) || key == "'" || key == '2') continue;
    for (final doubled in {'$key$key', if (key.length == 2) '${key[0]}$key'}) {
      table.putIfAbsent(doubled, () => table[key]!);
    }
  }
  return table;
}();

final Map<String, List<(String, double)>> _assimilated = {
  for (final MapEntry(key: sun, value: readings) in _sunLetters.entries)
    for (final vowel in const ['a', 'e', 'i'])
      for (final doubled in {'$sun$sun', if (sun.length == 2) '${sun[0]}$sun'})
        '$vowel$doubled': [for (final (arabic, cost) in _parse(readings)) ('ال$arabic', cost + .5)],
};

final Map<String, List<(String, double)>> _capitalReadings = {
  for (final MapEntry(:key, :value) in _capitals.entries) key: _parse(value),
};

bool _isConsonant(String unit) => !RegExp('^[aeiou]|^2[aeiou]').hasMatch(unit);

/// A word in Latin letters with what each of its units can mean.
class LatinInput {
  LatinInput(String word) : text = word.toLowerCase(), _word = word;

  final String text, _word;
  final Map<int, List<LatinOption>> _cache = {};

  List<LatinOption> optionsAt(int at, {required bool first}) =>
      _cache.putIfAbsent(first ? -1 - at : at, () => _optionsAt(at, first));

  List<LatinOption> _optionsAt(int at, bool first) {
    final options = <LatinOption>[];
    for (var length = 1; length <= 4 && at + length <= text.length; length++) {
      final unit = text.substring(at, at + length);
      final end = at + length == text.length;
      // A capital at the start may only be that of a sentence or name.
      final capital = length == 1 && at > 0 && _word != _word.toUpperCase() ? _capitalReadings[_word[at]] : null;
      final readings = capital ?? _table[unit]?[end && !first ? 2 : (first ? 0 : 1)];
      // A vowel that is typed twice is long.
      final halved = length == 1 && 'aeiou'.contains(unit) && at + 1 < text.length && text[at + 1] == unit;
      if (readings != null && !halved) {
        for (final (arabic, cost) in readings) {
          options.add(LatinOption(length, arabic, cost));
        }
        // A word of one unit, or a start that is also the end
        if (first && end) {
          for (final (arabic, cost) in _table[unit]![2]) {
            options.add(LatinOption(length, arabic, cost + .5));
          }
        }
      }
      if (first) {
        for (final (arabic, cost) in _assimilated[unit] ?? const <(String, double)>[]) {
          options.add(LatinOption(length, arabic, cost));
        }
      }
    }
    // A sign without a meaning here, such as a digit inside a word
    if (options.isEmpty) options.add(const LatinOption(1, '', 4));
    return options;
  }
}

/// What it costs that a letter of the word was not typed, or null if every
/// writer types it.
double? unwrittenCost(int letter, {required bool first, required bool last}) => switch (letter) {
  0x627 => first ? 3.2 : (last ? 2.2 : 1.9), // ا: slam
  0x648 || 0x64A => first ? null : (last ? 2.6 : 2.1), // و ي: ktyr, yom
  0x621 => last ? 1.2 : 2.4, // ء: sama
  0x623 || 0x625 || 0x626 || 0x624 => first ? 3.2 : 3, // أ إ ئ ؤ
  0x639 => 3.2, // ع: arab
  0x629 => 2.4, // ة
  0x649 => 2.4, // ى
  0x647 => last ? 2.6 : null, // ه: inno
  0x644 => first ? null : 3.4, // ل of an article that is not heard: wasalam
  _ => null,
};

class ArabicPrefix {
  const ArabicPrefix(this.arabic, this.latin, this.cost, {this.article = false});

  final String arabic, latin;
  final double cost;
  final bool article;

  /// Where the word behind this prefix starts in [text].
  int? match(String text) => text.startsWith(latin) ? latin.length : null;
}

/// Prefixes for words that the list has only without them.
const arabicPrefixes = [
  ArabicPrefix('ال', 'al', 1.6, article: true),
  ArabicPrefix('ال', 'el', 1.6, article: true),
  ArabicPrefix('ال', 'il', 1.8, article: true),
  ArabicPrefix('و', 'wa', 2.2),
  ArabicPrefix('و', 'w', 2.4),
  ArabicPrefix('و', 'we', 2.4),
  ArabicPrefix('وال', 'wal', 2.4, article: true),
  ArabicPrefix('وال', 'wel', 2.4, article: true),
  ArabicPrefix('ف', 'fa', 2.6),
  ArabicPrefix('ب', 'bi', 2.6),
  ArabicPrefix('ب', 'b', 3),
  ArabicPrefix('بال', 'bil', 2.4, article: true),
  ArabicPrefix('بال', 'bel', 2.4, article: true),
  ArabicPrefix('بال', 'bal', 2.6, article: true),
  ArabicPrefix('ل', 'li', 2.6),
  ArabicPrefix('ل', 'la', 3),
  ArabicPrefix('لل', 'lil', 2.4, article: true),
  ArabicPrefix('لل', 'lel', 2.4, article: true),
];

/// Set phrases, each with spellings of its words written together. Vowels,
/// doubled letters and the like are folded, so few spellings are enough.
/// Single words whose usual spelling says little about their letters, or that
/// frequency alone would get wrong. They come first, before what the search finds.
const arabicWords = {
  'قرآن': "quran qur'an koran 8oran qoran kuran",
  'القرآن': "alquran alqur'an elquran elqoran elkoran al2or2an",
  'صلاة': 'salah salaah solah',
  'سورة': 'surah surat soorah',
  'آية': 'ayah ayat',
  'إياك': 'iyyaka iyyak iyaka',
  'اهدنا': 'ihdina ehdina ihdinaa',
  'العالمين': 'alamin alameen al3alamin al3alameen aalameen',
  'نستعين': 'nastain nastaeen nasta3in nasta3een',
  'نعبد': 'nabudu na3budu na3bodo nabud',
  'الرحيم': 'arrahim arraheem alraheem alrahim erra7eem',
  'الصمد': 'assamad alsamad essamad',
  'قل': 'qul',
  'هو': 'huwa howa howwa',
  'هي': 'hiya heya hiyya',
  'أنت': 'anta anti ante enta enti ente inta inti',
  'إيمان': 'iman eeman imaan emaan',
  'إمام': 'imam emam',
  'حديث': 'hadith hadeeth 7adith 7adeeth 7adees',
  'دعاء': "dua duaa du'a du3a du3aa",
  'عشاء': "isha ishaa isha'",
  'عيد': 'eid 3eid',
  'عائشة': 'aisha aicha aysha 3a2isha 3aisha aishah',
  'عيسى': 'isa eesa 3isa 3issa issa',
  'علي': 'ali aly',
  'عمر': 'omar umar omer',
  'كان': 'kana',
  'آخرة': 'akhirah akhira a5era',
  'الآخرة': 'alakhirah alakhira al2akhira',
  'ملائكة': 'malaika malaikah mala2ika mala2eka',
  'إلى': 'ila',
  'على': 'ala 3ala',
  'عن': '3an',
  'لا': 'la laa',
  'ال': 'al el il',
  'عال': '3al 3ala-l 3el',
  'بال': 'bil bel',
  'لل': 'lil',
  'و': 'w wa we u',
  'قهوة': 'ahwe ahwa 2ahwe 2ahwa kahwa qahwa gahwa',
  'شاي': 'shay shai chai chay',
  'هلأ': 'halla2 hala2 halla',
  'هلق': 'hallak halla8 hallaq',
  'إزيك': 'ezayak ezzayak izzayak ezayek ezzayek izayyak',
  'يلا': 'yalla yala yallah',
  'عفوا': 'afwan 3afwan',
  'أهلا': 'ahlan ahla',
  'مرحبا': 'marhaban mar7aban marhaba mar7aba',
  'عبد الله': 'abdullah abdallah 3abdallah 3abdullah',
};

const arabicPhrases = {
  'إن شاء الله': 'inshallah inshaallah inshaa2allah enshallah nshallah inchallah insha2allah',
  'ما شاء الله': 'mashallah mashaallah mashaa2allah machallah mashalla',
  'الحمد لله': 'alhamdulillah el7amdulillah alhamdulilah elhamdulellah el7amdella 7amdulillah hamdulillah hamdella',
  'سبحان الله': 'subhanallah sub7anallah sobhanallah subhanalah',
  'بسم الله': 'bismillah besmellah bismilah',
  'بسم الله الرحمن الرحيم':
      'bismillahirrahmanirrahim bismillahalrahmanalrahim bismillaharrahmanarrahim '
      'bismillahirrahmanirraheem bismillahelrahmanelrahim',
  'السلام عليكم':
      'assalamualaikum salamualaikum salamalaikum assalamalaikum assalamoalaikum alsalamalaykum '
      'alsalamualaykum essalamalaikum salam3alaikum salamo3alaikum assalamu3alaykum alsalam3alaykom elsalam3alekom '
      'salam3alekom selamaleikum',
  'السلام عليكم ورحمة الله': 'assalamualaikumwarahmatullah assalamualaikumwarahmatallah',
  'السلام عليكم ورحمة الله وبركاته':
      'assalamualaikumwarahmatullahiwabarakatuh assalamualaikumwarahmatullahwabarakatuh '
      'assalamualaikumwarahmatullahiwabarakatu alsalam3alaykomwara7matallahwabarakato',
  'وعليكم السلام':
      'waalaikumassalam wa3alaikumassalam waalaikumsalam wa3alaikomalsalam walaikumassalam '
      'walaikumsalam wa3alekomelsalam waalaykumalsalam',
  'أستغفر الله': 'astaghfirullah astagfirullah astaghferallah asta3\'firullah astaghfirallah',
  'الله أكبر': 'allahuakbar allahakbar allahuakber allaho2akbar',
  'لا إله إلا الله': 'lailahaillallah lailahaillaallah lailahaellallah la2ilaha2illallah lailahailallah',
  'محمد رسول الله': 'muhammadrasulullah mohamedrasoolallah muhammadurrasulullah mu7ammadrasulallah',
  'صلى الله عليه وسلم':
      'saws sallallahualaihiwasallam sallaallahualayhiwasallam sallallahu3alayhiwasallam '
      'sallallahualayhiwasalam sallaallah3alayhwasallam',
  'عليه السلام': 'alaihissalam alayhissalam 3alayhissalam alayhialsalam 3alayhalsalam',
  'رضي الله عنه': 'radiallahuanhu radhiallahuanhu radiyallahuanhu radiallah3anh radiyallahu3anhu',
  'رضي الله عنها': 'radiallahuanha radhiallahuanha radiyallahuanha radiyallahu3anha',
  'جزاك الله خيرا':
      'jazakallahkhair jazakallahkhairan jazakallahkhayran jazakallahukhairan jazakallahukhayran '
      'gazakallahkhair jazakallahkheir jazakallah5eir',
  'بارك الله فيك': 'barakallahufeek barakallahfeek barakallahfik barakallahufik barakallahufikum',
  'إنا لله وإنا إليه راجعون':
      'innalillahiwainnailayhirajiun innalillahiwainnailaihirajioon '
      'innalillahwainnailayhirajeoun innalillahiwainnaelaihirajiun',
  'لا حول ولا قوة إلا بالله':
      'lahawlawalaquwwataillabillah lahawlawalakuwataillabillah la7awlawalaqowataillabellah '
      'lahaulawalaquwataillabillah',
  'أعوذ بالله من الشيطان الرجيم':
      'audhubillahiminashshaitanirrajim aoudhoubillahiminachaytanirajim '
      'a3uzubillahminalshaytanalrajeem auzubillahiminashaitanirrajeem',
  'حسبي الله ونعم الوكيل':
      'hasbiallahwanimalwakil hasbiyallahuwanimalwakeel 7asbiallahwane3malwakeel '
      'hasbunallahwanimalwakeel',
  'توكلت على الله': 'tawakkaltualallah tawakalt3alaallah tawakkaltualaallah',
  'يا الله': 'yaallah',
  'يا رب': 'yarab yarabb',
  'والله': 'wallah wallahi walla',
  'رمضان كريم': 'ramadankareem ramadankarim',
  'رمضان مبارك': 'ramadanmubarak ramadanmobarak',
  'عيد مبارك': 'eidmubarak 3eidmubarak eidmobarak 3idmubarak',
  'كل عام وأنتم بخير': 'kullaamwaantumbikhair kol3amwantombkheir kol3amwentobekheir kullu3amwaantumbikhayr',
  'صباح الخير': 'sabahalkhair sabahelkheir saba7elkheir sba7el5er sabahulkhair sabahelkhayr',
  'صباح النور': 'sabahalnoor sabahelnoor saba7elnoor sabahannoor sabahennoor',
  'مساء الخير': 'masaalkhair masaelkheir masa2elkheir masa2al5air msaelkheir masaulkhair',
  'مساء النور': 'masaalnoor masa2elnoor masaelnoor masaannoor',
  'تصبح على خير': 'tosba7alakheir tesba7alakheir tisbahalakhair tosba7onalakheir tisba7ala5er',
  'أهلا وسهلا': 'ahlanwasahlan ahlanwsahlan ahlawsahla ahlanwasahlaan',
  'مع السلامة': 'ma3assalama maassalama ma3elsalama maasalama ma3alsalama',
  'من فضلك': 'minfadlak menfadlak minfadlik minfadhlak',
  'لو سمحت': 'lawsamaht lawsama7t lausamaht',
  'على فكرة': '3alafekra alafikra',
  'لا شكر على واجب': 'lashukralawajib lashokr3alawajeb',
  'كيف حالك': 'keefhalak kayfahaluk kifhalak keef7alak kayfa7aluk kayfahaaluka kayfahalak',
};
