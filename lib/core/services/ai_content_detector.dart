import '../models/video_item.dart';

class AiContentDetector {
  static const String c2paVerifyUrl = 'https://contentcredentials.org/verify';
  static const String badgeLabel = '⚠ Possible AI';

  static const Set<String> _peerTubeAiKeys = {
    'videoaiusageset',
    'aiusageset',
    'videoaiusage',
    'aiusage',
    'aigenerated',
    'isaigenerated',
    'syntheticmedia',
    'aidisclosure',
    'aicontent',
  };

  static const Set<String> _negativeAiValues = {
    '',
    'none',
    'no',
    'false',
    '0',
    'unknown',
    'unspecified',
    'not_used',
    'not-used',
    'not used',
    'not_applicable',
    'n/a',
    'na',
    'human',
    'human_only',
    'original',
  };

  static const Set<String> _exactAiTags = {
    'ai',
    'ai generated',
    'ai-generated',
    'aigenerated',
    'ai video',
    'ai-video',
    'aivideo',
    'ai film',
    'ai movie',
    'ai art',
    'ai-art',
    'aiart',
    'ai animation',
    'ai voice',
    'ai slop',
    'generative ai',
    'generative-ai',
    'synthetic',
    'synthetic media',
    'deepfake',
    'deep fake',
    'sora',
    'veo',
    'veo2',
    'veo3',
    'veo 2',
    'veo 3',
    'midjourney',
    'runway',
    'runwayml',
    'runway gen',
    'kling',
    'kling ai',
    'klingai',
    'elevenlabs',
    'eleven labs',
    'pika',
    'pika labs',
    'luma',
    'luma dream machine',
    'hailuo',
    'haiper',
    'stable video',
    'stable diffusion',
    'dall-e',
    'dalle',
    'heygen',
    'synthesia',
    'suno ai',
    'udio',
  };

  static final List<RegExp> _keywordPatterns = [
    RegExp(r'\bai[\s\-]+generated\b', caseSensitive: false),
    RegExp(r'\bgenerated\s+(?:by|with|using)\s+ai\b', caseSensitive: false),
    RegExp(r'\b(?:made|created)\s+(?:by|with|using)\s+ai\b',
        caseSensitive: false),
    RegExp(
      r'\bai[\s\-]+(?:video|film|movie|short|animation|art|voice|slop|avatar|commercial|trailer)\b',
      caseSensitive: false,
    ),
    RegExp(
      r'\b(?:text[\s\-]+to[\s\-]+video|image[\s\-]+to[\s\-]+video|generative[\s\-]+ai|synthetic|deep[\s\-]?fake)\b',
      caseSensitive: false,
    ),
    RegExp(r'\bsora\b', caseSensitive: false),
    RegExp(r'\bveo(?:\s*[23])?\b', caseSensitive: false),
    RegExp(r'\bmidjourney\b', caseSensitive: false),
    RegExp(r'\brunway(?:\s*ml|\s*gen[\-\s]?\d)?\b', caseSensitive: false),
    RegExp(r'\bkling(?:\s*ai)?\b', caseSensitive: false),
    RegExp(r'\beleven\s*labs\b', caseSensitive: false),
    RegExp(
      r'\b(?:pika(?:\s*labs)?|luma(?:\s*dream\s*machine)?|haiper|hailuo|stable\s*video|stable\s*diffusion|dall[\-\s]?e|heygen|synthesia|suno\s*ai|udio)\b',
      caseSensitive: false,
    ),
    RegExp(
      r'(?:^|[\s,(\[\|•\-])#(ai|aigenerated|aivideo|aifilm|aiart|sora|veo|veo2|veo3|midjourney|runway|runwayml|kling|klingai|pika|hailuo|luma|elevenlabs)\b',
      caseSensitive: false,
    ),
  ];

  /// Inspects PeerTube JSON payloads for VideoAIUsageSet / structured AI usage flags.
  static bool hasPeerTubeAiUsage(Map<String, dynamic> json) {
    for (final entry in json.entries) {
      final normalizedKey = entry.key.toLowerCase().replaceAll('_', '');
      if (_peerTubeAiKeys.contains(normalizedKey) &&
          _isTruthyAiUsageValue(entry.value)) {
        return true;
      }
    }

    final pluginData = json['pluginData'];
    if (pluginData is Map<String, dynamic>) {
      for (final entry in pluginData.entries) {
        final normalizedKey = entry.key.toLowerCase().replaceAll('_', '');
        if ((_peerTubeAiKeys.contains(normalizedKey) ||
                normalizedKey.contains('aiusage') ||
                normalizedKey.contains('aigenerated')) &&
            _isTruthyAiUsageValue(entry.value)) {
          return true;
        }
        if (entry.value is Map<String, dynamic> &&
            hasPeerTubeAiUsage(entry.value as Map<String, dynamic>)) {
          return true;
        }
      }
    }

    return false;
  }

  static bool _isTruthyAiUsageValue(dynamic value) {
    if (value == null) return false;
    if (value is bool) return value;
    if (value is num) return value > 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      return !_negativeAiValues.contains(normalized);
    }
    if (value is List) {
      return value.any(_isTruthyAiUsageValue);
    }
    if (value is Map) {
      if (value.containsKey('id')) {
        final id = value['id'];
        if (id is num) return id > 0;
        if (id is String && !_negativeAiValues.contains(id.trim().toLowerCase())) {
          return true;
        }
      }
      if (value.containsKey('label')) {
        return _isTruthyAiUsageValue(value['label']);
      }
      if (value.containsKey('value')) {
        return _isTruthyAiUsageValue(value['value']);
      }
      for (final entry in value.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        if (_negativeAiValues.contains(key)) continue;
        if (_isTruthyAiUsageValue(entry.value)) return true;
      }
    }
    return false;
  }

  /// Checks title, description, and tags for explicit AI disclosure keywords.
  static bool hasExplicitAiKeywords({
    String? title,
    String? description,
    List<String> tags = const [],
    String? channelName,
  }) {
    for (final rawTag in tags) {
      final normalizedTag = rawTag
          .trim()
          .toLowerCase()
          .replaceFirst(RegExp(r'^#+'), '')
          .replaceAll(RegExp(r'\s+'), ' ');
      if (_exactAiTags.contains(normalizedTag)) {
        return true;
      }
    }

    final combined = [
      title ?? '',
      description ?? '',
      tags.join(' '),
    ].where((part) => part.trim().isNotEmpty).join('\n');

    if (combined.isEmpty) return false;
    for (final pattern in _keywordPatterns) {
      if (pattern.hasMatch(combined)) {
        return true;
      }
    }
    return false;
  }

  static bool isPossibleAiMetadata({
    String? title,
    String? description,
    List<String> tags = const [],
    String? channelName,
    bool peerTubeAiFlag = false,
  }) {
    if (peerTubeAiFlag) return true;
    return hasExplicitAiKeywords(
      title: title,
      description: description,
      tags: tags,
      channelName: channelName,
    );
  }

  static bool isPossibleAiItem(VideoItem item) {
    if (item.isPossibleAi) return true;
    return hasExplicitAiKeywords(
      title: item.title,
      description: item.description,
      tags: item.tags,
      channelName: item.channelName,
    );
  }
}
