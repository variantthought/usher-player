import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The hosted web player, as opposed to the browser extension. Odysee refuses
/// its feed requests, but its videos still play from a pasted link.
final bool isHostedWeb = kIsWeb && Uri.base.scheme.startsWith('http');

/// Remembers, for each video source, whether it answered during the latest Feed
/// load, so an empty Feed can say why.
class SourceHealth {
  static const Map<String, String> names = {
    'youtube': 'YouTube',
    'peertube': 'PeerTube',
    'odysee': 'Odysee',
    'archive': 'Archive',
  };

  final Set<String> _answered = {};
  final Map<String, String> _reasons = {};

  /// Sources that did not answer in an earlier load and were not asked since.
  Map<String, String> _earlier = {};

  void beginLoad() {
    _earlier = failures;
    _answered.clear();
    _reasons.clear();
  }

  void answered(String source) => _answered.add(source);

  void failed(String source, String reason) => _reasons[source] = reason;

  /// Reason per source that gave no answer at all. One failed request among
  /// answered ones does not count.
  Map<String, String> get failures => {
        for (final source in names.keys)
          if (!_answered.contains(source))
            if (_reasons[source] ?? _earlier[source] case final reason?)
              source: reason,
      };

  bool hasAnswered(String source) => _answered.contains(source);

  static String reasonFor(Object error) {
    if (error is TimeoutException) return 'too slow';
    if (error is http.ClientException) {
      return kIsWeb ? 'refused or no connection' : 'no connection';
    }
    return 'unexpected answer';
  }

  static String reasonForStatus(int status) => status >= 500
      ? 'site error ($status)'
      : 'refused ($status)';
}
