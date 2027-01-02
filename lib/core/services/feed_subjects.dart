import 'dart:math';

/// Finds what a video is about: 2 or 3 words of its title that stand together,
/// never 1. Works by itself, without a list of subjects and without training,
/// in the languages of [_smallWords]. A title in another language, or one that
/// says too little, has no subject: better none than a wrong one.
class SubjectFinder {
  const SubjectFinder._();

  static const int maxWords = 3;

  /// Below this, the words say too little to be a subject.
  static const double _lowest = 0.6;

  static const Map<String, String> _smallWords = {
    'en': 'the and for with from that this these those what when where how why '
        'who whom whose which you your yours me my mine we us our he him his '
        'she her it its they them their are was were been being have has had '
        'does did doing done will would could should might must shall can not '
        'but out off there here then than too very just now only also into '
        'onto over under after before between about against through during '
        'without within along around because while again further once all any '
        'both each few more most other some such own same still ever never '
        'always every everything nothing something someone everyone anything '
        'anyone really actually literally maybe probably almost already back '
        'down away like get gets got getting let is am be do if or as at by of '
        'on in to up so no an a i vs don didn doesn isn aren wasn won '
        'im ive youre thats whats dont cant wont didnt doesnt isnt',
    'fr': 'le la les un une des du de et ou mais donc ni ne pas plus moins que '
        'qui quoi dont où ce cet cette ces mon ma mes ton ta tes son sa ses '
        'notre nos votre vos leur leurs je tu il elle on nous vous ils elles '
        'me te se lui eux moi toi est sont était être été avoir ont avait fait '
        'faire fais dans sur sous avec sans pour par entre vers chez depuis '
        'pendant avant après comment pourquoi quand quel quelle quels quelles '
        'tout tous toute toutes très trop aussi encore déjà voici voilà si en '
        'au aux comme contre même cela ça ici là l d j n s c m t qu',
    'es': 'el la los las un una unos unas de del y o pero que quien cual como '
        'cuando donde por para con sin sobre entre hasta desde en al a su sus '
        'mi mis tu tus se lo le les nos es son era fue ser estar está están '
        'hay muy más menos ya no si sí también este esta estos estas ese esa '
        'eso esto todo todos toda todas qué cómo',
    'de': 'der die das den dem des ein eine einen einem einer und oder aber '
        'nicht mit ohne für von vom zu zum zur im in am an auf aus bei nach '
        'über unter vor durch gegen um wie was wer wo wann warum ist sind war '
        'waren wird werden hat haben ich du er sie es wir ihr man sich auch '
        'noch nur schon so sehr mehr als wenn dass dieser diese dieses',
    'pt': 'o a os as um uma uns umas de do da dos das e ou mas que quem qual '
        'como quando onde por para com sem sobre entre até desde em no na nos '
        'nas ao à seu sua seus suas meu minha se é são era foi ser estar está '
        'há muito mais menos já não sim também este esta isso isto esse essa '
        'todo todos toda todas pelo pela',
    'it': 'il lo la i gli le un uno una di del dello della dei degli delle e o '
        'ma che chi quale come quando dove per con senza su sul sulla tra fra '
        'fino da dal dalla in nel nella al alla suo sua suoi sue mio mia si è '
        'sono era essere stato ha hanno molto più meno già non anche questo '
        'questa questi queste quello quella tutto tutti perché l d un',
    'nl': 'de het een en of maar niet met zonder voor van naar op in uit bij '
        'na over onder door tegen om hoe wat wie waar wanneer waarom is zijn '
        'was waren wordt worden heeft hebben ik jij je hij zij ze wij we men '
        'zich ook nog alleen al zo zeer meer als dan dat die deze dit',
  };

  /// Small words that may stand inside a subject: "house of cards".
  static const Set<String> _links = {
    'of', 'the', 'and', 'de', 'du', 'des', 'la', 'le', 'les', 'et', 'd', 'l', //
    'del', 'y', 'da', 'do', 'e', 'di', 'della', 'der', 'und', 'von', 'van',
    'en', 'vs',
  };

  /// What is joined by these may also be two subjects.
  static const Set<String> _joins = {'and', 'et', 'y', 'e', 'und', 'en', 'vs'};

  /// Words about the video itself, a date, or what titles shout. In any title,
  /// they are not the subject.
  static final Set<String> _emptyWords = _split(
    'official video videos audio full live watch watching stream streaming '
    'news breaking broadcast update updates report reports daily weekly '
    'latest clip clips short shorts reel reels trailer teaser promo preview '
    'episode episodes ep season part parts pt chapter vol volume series show '
    'channel hd uhd fhd hq 4k 8k remastered remaster uncut extended version '
    'edition original feat featuring ft prod remix cover reaction react '
    'reacts review reviews explained explain explains tutorial guide tips '
    'tricks hacks vlog podcast interview highlights highlight compilation '
    'moments moment funny amazing insane crazy epic ultimate complete free '
    'download subscribe subtitled subtitles dubbed explicit clean lyric '
    'lyrics visualizer behind scenes bonus special youtube peertube odysee '
    'lbry archive internet web untitled unknown creator uploaded upload www '
    'http https com org net thing things stuff way ways time times year years '
    'day days today tonight tomorrow yesterday week weeks month months hour '
    'hours minute minutes second seconds morning evening night new newest old '
    'good great best worst top big real true first last next one two three '
    'four five six seven eight nine ten hundred thousand million billion '
    'people person guy guys make makes made making know knows knew think take '
    'takes took see seen come comes came want wants use using used need needs '
    'try tries tried trying say says said tell told look looks give gives '
    'gave find finds found go goes going went gone happened happens start '
    'starts started end ends ending return returns returning '
    'january february march april june july august september october november '
    'december jan feb mar apr jun jul aug sep sept oct nov dec monday tuesday '
    'wednesday thursday friday saturday sunday mon tue tues wed thu thur '
    'thurs fri sat sun '
    'vidéo vidéos officiel officielle direct actualités actualité actu jt '
    'émission émissions épisode épisodes saison partie chapitre complet '
    'expliqué expliquée expliqués complète intégrale extrait extraits bande annonce résumé nouveau '
    'nouvelle nouveaux nouvelles meilleur meilleurs meilleure grand grande '
    'premier première dernier dernière jour jours semaine mois année années '
    'ans heure heures matin soir nuit aujourd hui hier demain janvier février '
    'mars avril juin juillet août septembre octobre novembre décembre lundi '
    'mardi mercredi jeudi vendredi samedi dimanche '
    'vídeo vídeos oficial directo noticias noticia episodio temporada parte '
    'completo completa resumen nuevo nueva mejor mejores día días semana mes '
    'año años hoy ayer enero febrero marzo abril mayo junio julio agosto '
    'septiembre octubre noviembre diciembre lunes martes miércoles jueves '
    'viernes sábado domingo '
    'offiziell offizielles folge staffel teil neue neuer neues beste besten '
    'tag tage woche monat jahr jahre heute gestern januar februar märz mai '
    'juni juli oktober dezember montag dienstag mittwoch donnerstag freitag '
    'samstag sonntag nachrichten notícias ao vivo ufficiale notizie puntata '
    'aflevering seizoen nieuws',
  );

  /// Words that are fine in a subject but say little alone.
  static final Set<String> _weakWords = _split(
    'world life story stories history inside secret secrets truth future past '
    'home house man men woman women game games movie movies film films music '
    'song songs documentary documentaire documental science build builds '
    'building built work works working big small huge giant tiny finally meet '
    'meets visit visits talk talks speaks speech says reveals shows turns '
    'gets wins loses vs against inside open opens close monde vie histoire '
    'homme femme maison jeu jeux musique chanson hidden perfect simple easy '
    'better worse changed changes announces announced leads lead beats beat '
    'hits hit calls called warns warned faces faced keeps kept brings wanted '
    'killed kills dies died happening looking doing playing plays play '
    'rencontre annonce parle révèle découvre raconte revient face',
  );

  static Set<String> _split(String words) =>
      words.split(' ').where((w) => w.isNotEmpty).toSet();

  static final Map<String, Set<String>> _small = {
    for (final MapEntry(:key, :value) in _smallWords.entries)
      key: _split(value),
  };

  /// Lower case, without accents and without a plural "s", to compare words.
  static String plain(String word) {
    const from = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿœæ';
    const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
    final buffer = StringBuffer();
    for (final rune in word.toLowerCase().runes) {
      final char = String.fromCharCode(rune);
      final at = from.indexOf(char);
      buffer.write(at < 0 ? char : to[at]);
    }
    final text = buffer.toString();
    return text.length > 3 && text.endsWith('s') && !text.endsWith('ss')
        ? text.substring(0, text.length - 1)
        : text;
  }

  static final Set<String> _plainEmpty = {
    for (final w in _emptyWords) plain(w),
  };
  static final Set<String> _plainWeak = {for (final w in _weakWords) plain(w)};

  static final RegExp _noise = RegExp(
    r'\b\d{1,3}\s*[-–:]\s*\d{1,3}\b|'
    r'https?://\S+|www\.\S+|[#@]\S+|\[[^\]]*\]|\([^)]*\)|\{[^}]*\}',
  );

  /// Where one part of a title ends. Words of two parts are never one subject.
  static final RegExp _breaks =
      RegExp(r'''[|•:;!?…"“”«»/]+|\.(?=\s|$)|,(?=\s)|\s[-–—]+\s|[–—]''');

  static final RegExp _apostrophe = RegExp("['’`´]");
  static final RegExp _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);
  static final RegExp _digit = RegExp(r'^\d+$');
  static final RegExp _code = RegExp(
    r'^(\d+(p|k|fps|hz|bit|mb|gb|th|st|nd|rd|e|eme|h|min|am|pm|ans|yo)|(ep|pt|vol|ch|no)\d+|s\d+e\d+|e\d+)$',
  );

  /// Letters of the languages with a word list.
  static final RegExp _knownLetters =
      RegExp(r'''^[a-z0-9àáâãäåæçèéêëìíîïñòóôõöœùúûüýÿß]+$''');

  /// The language of [title], of those with a word list, or null. Small words
  /// tell; without any, it is the user's own [language].
  static String? _languageOf(String title, String language) {
    final words = [
      for (final m in _word.allMatches(title.toLowerCase())) m[0]!,
    ];
    if (words.isEmpty) return null;
    final unknown = words.where((w) => !_knownLetters.hasMatch(w)).length;
    if (unknown * 4 > words.length || (unknown > 0 && words.length < 4)) {
      return null;
    }
    String? best;
    var most = 0;
    final order = {
      if (_small.containsKey(language)) language,
      'en',
      ..._small.keys,
    };
    for (final code in order) {
      final hits = words.where(_small[code]!.contains).length;
      if (hits > most) {
        best = code;
        most = hits;
      }
    }
    if (best == null && unknown > 0) return null;
    return best ?? (_small.containsKey(language) ? language : 'en');
  }

  /// The words of [title] that say something, by part, in their order.
  static List<List<_Word>> _partsOf(
    String title, {
    required String language,
    required Set<String> channelWords,
  }) {
    final code = _languageOf(title, language);
    if (code == null) return const [];
    final small = _small[code]!;
    final cleaned = title.replaceAll(_noise, ' ');
    final parts = <List<_Word>>[];
    for (final part in cleaned.split(_breaks)) {
      var words = <_Word>[];
      void cut() {
        if (words.isNotEmpty) parts.add(words);
        words = <_Word>[];
      }

      var gap = 0;
      var isJoined = false;
      // "l'histoire" is "histoire", "Trump's" is "Trump", "don't" is small.
      final text = part
          .replaceAllMapped(
            RegExp("\\b([dljnsmtc]|qu|all|dell|nell|un)$_apostrophePattern(?=\\p{L})",
                caseSensitive: false, unicode: true),
            (_) => '',
          )
          .replaceAll(
            RegExp("$_apostrophePattern(s|re|ve|ll|d|m)\\b",
                caseSensitive: false),
            '',
          )
          .replaceAll(RegExp("n$_apostrophePattern" r"t\b"), ' not ')
          .replaceAll(_apostrophe, ' ');
      final hasLower = text.contains(RegExp(r'\p{Ll}{2}', unicode: true));
      for (final match in _word.allMatches(text)) {
        final raw = match[0]!;
        final lower = raw.toLowerCase();
        final key = plain(lower);
        final isName = raw != lower && (hasLower || raw.length > 1);
        if (_digit.hasMatch(lower)) {
          // A number that belongs to a name: "Boeing 747", "iPhone 17". Not a
          // year, a date, a score or a place in a list.
          final n = int.tryParse(lower) ?? 9999;
          if (words.isNotEmpty &&
              gap == 0 &&
              words.last.isName &&
              !words.last.isNumber &&
              !(n >= 1900 && n <= 2100) &&
              n <= 9999) {
            words.add(_Word(lower, isName: true, isNumber: true));
          } else {
            cut();
          }
          continue;
        }
        if (small.contains(lower) || lower.length < 2) {
          if (!_links.contains(lower)) {
            cut();
          } else {
            gap++;
            isJoined |= _joins.contains(lower);
          }
          continue;
        }
        if (_plainEmpty.contains(key) ||
            _code.hasMatch(lower) ||
            _small['en']!.contains(lower) && code != 'fr' ||
            channelWords.contains(key)) {
          cut();
          gap = 0;
          isJoined = false;
          continue;
        }
        if (gap > 2) cut();
        words.add(
          _Word(lower, isName: isName, isAfterAnd: isJoined && words.isNotEmpty),
        );
        gap = 0;
        isJoined = false;
      }
      cut();
    }
    return parts;
  }

  static const String _apostrophePattern = "['’`´]";

  /// The words of a channel's name that are not its subject but its label.
  static Set<String> wordsOfChannel(String name) => {
        for (final m in _word.allMatches(name.toLowerCase())) plain(m[0]!),
      };

  /// Words that come back in most of a channel's titles, such as the name of a
  /// show: they say who it is, not what the video is about.
  static Set<String> repeatedWords(Iterable<String> titles) {
    final counts = <String, int>{};
    var all = 0;
    for (final title in titles) {
      all++;
      for (final w in {
        for (final m in _word.allMatches(title.toLowerCase())) plain(m[0]!),
      }) {
        counts[w] = (counts[w] ?? 0) + 1;
      }
    }
    if (all < 4) return const {};
    return {
      for (final MapEntry(:key, :value) in counts.entries)
        if (value * 2 > all && key.length > 1) key,
    };
  }

  /// What a video is about, or an empty list.
  ///
  /// [shared] tells in how many of the user's videos a word is; words he comes
  /// back to say more.
  static List<String> find(
    String title, {
    List<String> tags = const [],
    String channel = '',
    Set<String> repeated = const {},
    String language = 'en',
    Map<String, int> shared = const {},
  }) {
    final own = wordsOfChannel(channel);
    final tagWords = {
      for (final tag in tags)
        for (final m in _word.allMatches(tag.toLowerCase())) plain(m[0]!),
    };
    final tagPhrases = {
      for (final tag in tags)
        [for (final m in _word.allMatches(tag.toLowerCase())) plain(m[0]!)]
            .join(' '),
    };
    List<String> bestOf(Set<String> channelWords) => _best(
          _partsOf(title, language: language, channelWords: channelWords),
          tagWords: tagWords,
          tagPhrases: tagPhrases,
          shared: shared,
        );
    final found = bestOf({...own, ...repeated});
    // "Wooden Boats" on the channel Wooden Boats: nothing else is left.
    return found.isNotEmpty || own.isEmpty ? found : bestOf(const {});
  }

  static List<String> _best(
    List<List<_Word>> parts, {
    required Set<String> tagWords,
    required Set<String> tagPhrases,
    required Map<String, int> shared,
  }) {
    // When most words have a capital, a capital says nothing.
    final words = parts.expand((p) => p).toList();
    final names = words.where((w) => w.isName && !w.isNumber).length;
    final namesTell = names > 0 && names * 10 <= words.length * 6;
    double worth(_Word w) {
      if (w.isNumber) return 1;
      final key = plain(w.text);
      var score = _plainWeak.contains(key) ? 0.3 : 1.0;
      if (w.text.length <= 2) score -= 0.5;
      if (namesTell && w.isName) score += 0.8;
      if (tagWords.contains(key)) score += 0.6;
      score += min(1.2, 0.6 * max(0, (shared[key] ?? 0) - 1));
      return score;
    }

    var best = const <_Word>[];
    var bestScore = 0.0;
    for (final part in parts) {
      for (var size = 2; size <= maxWords; size++) {
        for (var i = 0; i + size <= part.length; i++) {
          final group = part.sublist(i, i + size);
          if (group.first.isNumber) continue;
          if (group.map((w) => plain(w.text)).toSet().length < size) continue;
          if (group.every((w) => _plainWeak.contains(plain(w.text)))) continue;
          var score =
              group.map(worth).fold(0.0, (a, b) => a + b) / size;
          if (score < _lowest) continue;
          // Three strong words say more than two; a weak third one does not.
          if (size == 3) score += group.map(worth).reduce(min) >= 1 ? 0.15 : 0;
          if (tagPhrases.contains(
            group.map((w) => plain(w.text)).join(' '),
          )) {
            score += 0.5;
          }
          if (group.skip(1).any((w) => w.isAfterAnd)) score -= 0.2;
          // The first words of a title say most.
          score -= 0.02 * i + 0.05 * parts.indexOf(part);
          if (score > bestScore) {
            bestScore = score;
            best = group;
          }
        }
      }
    }
    return [for (final w in best) w.text];
  }

  /// The two words of a subject of three that say most, for a second search.
  static List<String> closestPair(List<String> words) {
    if (words.length <= 2) return words;
    double worth(String w) =>
        (_plainWeak.contains(plain(w)) ? 0 : 1) +
        (_digit.hasMatch(w) ? 0.5 : 0);
    final first = worth(words[0]) + worth(words[1]);
    final last = worth(words[1]) + worth(words[2]);
    return last > first ? words.sublist(1) : words.sublist(0, 2);
  }

  /// The words of a title that say something, for "Less Like This".
  static List<String> wordsOf(
    String title, {
    String channel = '',
    Set<String> repeated = const {},
    String language = 'en',
    int count = 4,
  }) {
    final found = <String>{};
    for (final part in _partsOf(
      title,
      language: language,
      channelWords: {...wordsOfChannel(channel), ...repeated},
    )) {
      for (final w in part) {
        if (!w.isNumber) found.add(w.text);
      }
    }
    return found.take(count).toList();
  }

  /// The words of [text] to compare subjects with.
  static Set<String> keysOf(String text) => {
        for (final m in _word.allMatches(text)) plain(m[0]!),
      };

  /// Whether the [words] stand close together somewhere in [text].
  static bool holdsTogether(String text, Set<String> words) {
    final found = [for (final m in _word.allMatches(text)) plain(m[0]!)];
    for (var i = 0; i < found.length; i++) {
      if (!words.contains(found[i])) continue;
      if (found.skip(i).take(words.length + 2).toSet().containsAll(words)) {
        return true;
      }
    }
    return false;
  }

  /// Whether the small words of [title] are those of a language that is none of
  /// [languages]. Without such words, nobody can tell, and it is not.
  static bool isOther(String title, List<String> languages) {
    final words = [
      for (final m in _word.allMatches(title.toLowerCase())) m[0]!,
    ];
    if (words.isEmpty) return false;
    int hitsOf(String code) =>
        words.where(_small[code]?.contains ?? (_) => false).length;
    final own = languages.map(hitsOf).fold(0, max);
    if (languages.any((l) => !_small.containsKey(l))) return false;
    final unknown = words.where((w) => !_knownLetters.hasMatch(w)).length;
    if (unknown * 2 > words.length) return true;
    return _small.keys
        .where((code) => !languages.contains(code))
        .any((code) => hitsOf(code) > own + (own > 0 ? 1 : 0));
  }

  /// Two subjects are the same when two of their words are.
  static bool isSame(Set<String> a, Set<String> b) =>
      a.where(b.contains).length >= 2;

  /// Two subjects touch when one telling word is in both: Trump and tariffs,
  /// Trump and Putin.
  static bool touches(Set<String> a, Set<String> b) =>
      a.any((w) => b.contains(w) && !_plainWeak.contains(w) && !_digit.hasMatch(w));
}

class _Word {
  /// As in the title, in lower case, for the search.
  final String text;
  final bool isName;
  final bool isNumber;
  final bool isAfterAnd;

  _Word(
    this.text, {
    required this.isName,
    this.isNumber = false,
    this.isAfterAnd = false,
  });
}
