import 'package:flutter/widgets.dart';

/// Reduces a language tag such as `pt-BR` to its code (`pt`), or returns null
/// when [raw] is not a usable language code.
String? normalizeCaptionLanguage(String? raw) {
  final code = raw?.trim().toLowerCase().split(RegExp('[-_]')).first ?? '';
  return code != 'und' && RegExp(r'^[a-z]{2,3}$').hasMatch(code) ? code : null;
}

/// The caption language to load: [languageOverride] when set, otherwise the
/// device language, with `en` as the fallback.
String resolveCaptionLanguage([String? languageOverride]) {
  final raw = languageOverride ??
      WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  return normalizeCaptionLanguage(raw) ?? 'en';
}
