// ignore_for_file: equal_elements_in_set
/// 聊天内容本地屏蔽词检测。
///
/// 发送前在客户端拦截，不写数据库：命中后 UI 走「审核中 → 警告」流程，
/// 并由 ChatModerationStore 把连续违规次数上报到云端做禁言判定。
/// 词表覆盖常见中文/英文/日文/韩文/俄文/西班牙文/法文/德文/葡萄牙文/
/// 意大利文/阿拉伯文/印地文/土耳其文/印尼文的辱骂与不良词语。
abstract final class ChatProfanity {
  /// 词表统一小写；检测时先做 Unicode 归一化与常见变体替换。
  // 用 final 而非 const：便于分语言分组罗列同义词，重复项由 Set 自动去重。
  static final Set<String> _terms = <String>{
    // 中文
    '操你妈', '草你妈', '你妈的', '妈的', '妈卖批', '尼玛', '特么',
    '傻逼', '煞笔', '沙比', '傻叉', '鸡巴', '屌你', '骚逼', '做爱', '性交',
    '自慰', '手淫', '口交', '肛交', '强奸', '轮奸', '色情', '裸照', '淫秽',
    '嫖娼', '卖淫',
    // 英文
    'fuck', 'fucking', 'motherfucker', 'shit', 'bullshit', 'bitch',
    'dickhead', 'asshole', 'bastard', 'whore', 'slut', 'porn', 'rape',
    'dirtywhore',
    // 日文
    'くそ', 'クソ', 'ばか', 'バカ', 'アホ', '死ね', 'しね', '痴漢', 'レイプ',
    'ポルノ', 'セックス', 'クソ野郎', 'バカヤロー',
    // 韩文
    '씨발', '시발', '개새끼', '병신', '미친놈', '자지', '보지', '섹스', '강간',
    // 俄文
    'хуй', 'хуе', 'пизда', 'пизд', 'ебать', 'ебан', 'сука', 'мудак',
    'долбаёб', 'трахать', 'изнасилование',
    // 西班牙文
    'mierda', 'puta', 'puto', 'cabrón', 'cabron', 'coño', 'cono', 'joder',
    'pendejo', 'hijodeputa', 'marica', 'culero', 'violacion', 'porno',
    // 法文
    'merde', 'putain', 'connard', 'salope', 'enfoiré', 'enfoire', 'chatte',
    'viol', 'enculé', 'encule',
    // 德文
    'scheiße', 'scheisse', 'scheiss', 'arschloch', 'hurensohn',
    'fotze', 'schwuchtel', 'vergewaltigung',
    // 葡萄牙文
    'merda', 'caralho', 'foda', 'cuzão', 'cuzao', 'vagabundo', 'safado',
    'estupro',
    // 意大利文
    'puttana', 'cazzo', 'stronzo', 'coglione', 'troia', 'stupro',
    // 阿拉伯文
    'قحبة', 'عاهرة', 'خرا', 'سكس', 'اغتصاب',
    // 印地文
    'चूत', 'लंड', 'रंडी', 'बकचोद', 'बलात्कार',
    // 土耳其文
    'orospu', 'amcık', 'piç', 'kahpe', 'tecavüz',
    // 印尼文
    'anjing', 'bangsat', 'tolol', 'kontol', 'memek', 'perkosa',

    // ---- 常见变体 / 错拼 / 缩写（英文）----
    'fack', 'fck', 'fuk', 'fcking', 'fuking', 'fuckin', 'fucka', 'fucker',
    'fucked', 'fuxk', 'phuck', 'fucc', 'fukkk', 'fackyou', 'fuckoff',
    'shit', 'shite', 'shitty', 'sh1t', 'sh*t', 'bullshit', 'horseshit',
    'bich', 'biatch', 'bytch', 'bitchass', 'bitchy',
    'arsehole', 'asswhole', 'a-hole', 'ahole', 'asswipe', 'asshat',
    'bassterd', 'bastardo', 'basterd',
    'cunt', 'c*nt', 'kun†', 'twat', 'wanker', 'tosser', 'bugger',
    'd1ck', 'dickface', 'dickhead', 'prick', 'cock', 'dick',
    'puss', 'pussy', 'pussie', 'slutty', 'whore', 'hore', 'hoebag',
    'rapist', 'rape', 'porn', 'porno', 'porny', 'xxxporn',
    'motherfucker', 'mothafucka', 'fuckyou', 'stfu', 'gtfo',
    'nmsl', 'cnm', 'wdnmd', 'tmd', 'sb', '2b',

    // ---- 中文变体 / 缩写 ----
    '草泥马', '操泥马', '艹你妈', '艹尼玛', '草你妈', '操你妈',
    '你麻痹', '你妈逼', '妈卖批', '麻卖批', '你妈的', '他妈的', '她妈的',
    '傻b', '傻B', '煞b', '沙b', '智障', '脑残', '弱智', '废物点心',
    '鸡巴', '几把', '屌丝', '屌你', '骚货', '贱人', '贱货', '婊子',
    '做爱', '性交', '艹', '自慰', '手淫', '打飞机', '口交', '肛交',
    '强奸', '轮奸', '迷奸', '色情', '裸照', '淫秽', '淫荡',
    '嫖娼', '卖淫', '援交', '一夜情',

    // ---- 日文变体 ----
    'クソッ', 'くそっ', 'クソ野郎', 'バカヤロウ', 'バカヤロー', '馬鹿野郎',
    'あほう', 'アホウ', '死ねば', 'くたばれ', 'クタバレ', 'しにやがれ',
    '痴漢', 'レイプ', '強姦', 'ポルノ', 'セックス', 'ファック', 'ヤリマン',
    'ヤリモク', '浮気', '不倫',
    // ---- 韩文变体 ----
    '씨빨', '씨발년', '시발놈', '개색끼', '개자식', '미친년', '미친개',
    '병신년', '창년', '창녀', '자지', '보지', '강간', '섹스', '야동',
    '닥쳐', '꺼져',
    // ---- 俄文变体 ----
    'хуё', 'хуя', 'хуйло', 'пиздец', 'пиздюк', 'еба', 'ебанный', 'ёбанный',
    'сукин', 'сукабля', 'мудило', 'мудак', 'долбаеб', 'пидор', 'педик',
    'гандон', 'трахать', 'трахаться', 'порнуха', 'изнасилование',
    'гнида', 'чмо', 'заебал', 'заебись',

    // ---- 西班牙文变体 ----
    'mierd', 'mierdas', 'puta', 'putas', 'puto', 'putos', 'cabrón',
    'cabrones', 'cabronada', 'coño', 'coños', 'joder', 'jodido', 'jodienda',
    'pendejo', 'pendeja', 'hijodeputa', 'hijo de puta', 'hijosdeputa',
    'marica', 'maricon', 'maricón', 'culero', 'culeros', 'violacion',
    'violación', 'porno', 'pornografia', 'cagon', 'me cago',
    // ---- 法文变体 ----
    'merde', 'merdique', 'putain', 'putains', 'connard', 'connasse',
    'salope', 'salopard', 'enfoiré', 'enfoire', 'enculé', 'encule',
    'pédale', 'pedale', 'bordel', 'viol', 'violeur', 'porno', 'pornographie',
    'nique', 'niquer', 'fils de pute', 'fdp',
    // ---- 德文变体 ----
    'scheiße', 'scheisse', 'scheiss', 'scheisser', 'arschloch',
    'arschlöcher', 'hurensohn', 'hurensöhne', 'fotze', 'schwuchtel',
    'vergewaltigung', 'porno', 'fick', 'ficken', 'ficker', 'verdammt',
    'drecksack', 'vollidiot',
    // ---- 葡萄牙文变体 ----
    'merda', 'merdoso', 'caralho', 'caralhos', 'foda', 'foder', 'fodido',
    'cuzão', 'cuzao', 'vagabundo', 'safado', 'estupro', 'porno',
    'bosta', 'puta', 'puto', 'cu', 'cuzinho',
    // ---- 意大利文变体 ----
    'puttana', 'puttane', 'cazzo', 'cazzi', 'stronzo', 'stronzi',
    'coglione', 'coglioni', 'troia', 'stupro', 'porno', 'merda',
    'fanculo', 'vaffanculo', 'figlio di puttana', 'cagare', 'merdoso',

    // ---- 阿拉伯文变体 ----
    'قحبة', 'عاهرة', 'خرا', 'سكس', 'اغتصاب', 'كسم', 'نيك', 'زنا',
    'لعنة', 'ملعون', 'حمار', 'كلب', 'قذر',
    // ---- 印地文变体 ----
    'चूत', 'चूतिया', 'लंड', 'लोडा', 'रंडी', 'बकचोद', 'बलात्कार',
    'सेक्स', 'गांड', 'भोसड़ी', 'भोसDI', 'चूडी', 'हारामी', 'गंदा',
    // ---- 土耳其文变体 ----
    'orospu', 'amcık', 'piç', 'kahpe', 'tecavüz', 'porno', 'sik',
    'sikiş', 'sikik', 'gerizekalı', 'mal', 'şerefsiz', 'namussuz',
    // ---- 印尼文 / 马来文变体 ----
    'anjing', 'bangsat', 'tolol', 'kontol', 'memek', 'perkosa',
    'goblok', 'bego', 'kampret', 'babi', 'bangsanya', 'jancuk',
    'celaka', 'sialan', 'porno',
    // ---- 其它常见 ----
    'fuck', 'shit', 'bitch', 'damn', 'crap', 'ass', 'bastard',
  }.map(_normalize).toSet();

  /// 归一化：转小写 → 去掉组合音标 → 常见 leet/标点变体替换。
  /// 中文、日文、韩文、俄文等词按原文直接匹配。
  static String _normalize(String input) {
    final lower = input.toLowerCase();
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      // Unicode 组合变音符号（0300-036F）：去掉后西/法/德文重音词可统一匹配。
      if (rune >= 0x0300 && rune <= 0x036f) continue;
      buffer.writeCharCode(rune);
    }
    return buffer
        .toString()
        .replaceAll(RegExp(r'[*._\-]'), '')
        .replaceAll('0', 'o')
        .replaceAll('1', 'i')
        .replaceAll('3', 'e')
        .replaceAll('4', 'a')
        .replaceAll('5', 's')
        .replaceAll('7', 't')
        .replaceAll('@', 'a')
        .replaceAll('\$', 's')
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ة', 'ه');
  }

  static bool _asciiOnly(String value) {
    for (final rune in value.runes) {
      if (rune > 0x7f) return false;
    }
    return true;
  }

  /// 文本中是否含屏蔽词。
  static bool contains(String text) {
    if (text.isEmpty) return false;
    final normalized = _normalize(text);
    if (normalized.isEmpty) return false;
    for (final term in _terms) {
      if (!normalized.contains(term)) continue;
      // 纯拉丁词用词边界，避免 "ass" 命中 "class" 这类误杀。
      if (_asciiOnly(term)) {
        final pattern = RegExp(
          r'(^|[^a-z0-9])' + RegExp.escape(term) + r'([^a-z0-9]|$)',
        );
        if (pattern.hasMatch(normalized)) return true;
      } else {
        return true;
      }
    }
    return false;
  }
}
