// ============================================================================
// TITLE: Usher Core Fix — Match PlayerRouter.parseUrl & PrivacyYtPlayer Signature
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';
import '../../router/player_router.dart';
import '../widgets/native_stream_player.dart';
import '../widgets/playback_restriction_overlay.dart';
import '../widgets/privacy_yt_player.dart';

class UnifiedPlayerScreen extends StatefulWidget {
  final String? initialUrl;
  final LocalLibrary? library;
  final bool isActiveTab;

  const UnifiedPlayerScreen({
    super.key,
    this.initialUrl,
    this.library,
    this.isActiveTab = true,
  });

  @override
  State<UnifiedPlayerScreen> createState() => _UnifiedPlayerScreenState();
}

class _UnifiedPlayerScreenState extends State<UnifiedPlayerScreen> {
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const List<String> _invidiousMetaMirrors = [
    'https://inv.nadeko.net',
    'https://yewtu.be',
    'https://invidious.nerdvpn.de',
  ];

  late final TextEditingController _urlController;
  ParsedVideoRoute? _activeRoute;
  String? _resolvedStreamUrl;
  String? _resolvedTitle;
  String? _resolvedChannelName;
  String? _resolvedChannelId;
  String? _resolvedThumbnailUrl;
  String? _resolvedInstanceHost;
  bool _isResolving = false;
  bool _isTogglingFavorite = false;
  String? _restrictionMessage;
  String? _restrictionUrl;
  int _loadNonce = 0;
  bool? _isImmersiveUi;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    if (widget.initialUrl != null && widget.initialUrl!.trim().isNotEmpty) {
      _loadUrl(widget.initialUrl!);
    }
  }

  @override
  void didUpdateWidget(covariant UnifiedPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.initialUrl?.trim() ?? '';
    if (incoming.isNotEmpty && incoming != (oldWidget.initialUrl?.trim() ?? '')) {
      _urlController.text = incoming;
      _loadUrl(incoming);
    }
  }

  String _platformLabel(VideoPlatform platform) {
    switch (platform) {
      case VideoPlatform.youtube:
        return 'YOUTUBE';
      case VideoPlatform.peertube:
        return 'PEERTUBE';
      case VideoPlatform.dailymotion:
        return 'DAILYMOTION';
      case VideoPlatform.directStream:
        return 'DIRECT';
      case VideoPlatform.unknown:
        return 'WEB';
    }
  }

  VideoItem _buildCurrentVideoItem(
    ParsedVideoRoute route, {
    String? title,
    String? channelName,
    String? channelId,
    String? thumbnailUrl,
    String? instanceHost,
  }) {
    final label = _platformLabel(route.platform);
    final resolvedTitle = title?.trim();
    final cleanTitle = (resolvedTitle != null && resolvedTitle.isNotEmpty)
        ? resolvedTitle
        : (route.videoId.isNotEmpty
            ? '$label • ${route.videoId}'
            : route.originalUrl);

    final resolvedChannel = channelName?.trim();
    final cleanChannel = (resolvedChannel != null && resolvedChannel.isNotEmpty)
        ? resolvedChannel
        : label;

    final resolvedChannelId = channelId?.trim();
    final cleanChannelId =
        (resolvedChannelId != null && resolvedChannelId.isNotEmpty)
            ? resolvedChannelId
            : null;

    final resolvedThumb = thumbnailUrl?.trim();
    final thumbUrl = (resolvedThumb != null && resolvedThumb.isNotEmpty)
        ? resolvedThumb
        : (route.platform == VideoPlatform.youtube && route.videoId.isNotEmpty
            ? 'https://i.ytimg.com/vi/${route.videoId}/hqdefault.jpg'
            : '');

    final parsedUri = Uri.tryParse(route.originalUrl);
    final explicitHost = instanceHost?.trim();
    final host = (explicitHost != null && explicitHost.isNotEmpty)
        ? explicitHost
        : (route.instanceHost ??
            ((parsedUri != null && parsedUri.host.isNotEmpty)
                ? parsedUri.host
                : null));

    return VideoItem(
      id: '${label.toLowerCase()}_${route.videoId.isNotEmpty ? route.videoId : route.originalUrl.hashCode}',
      title: cleanTitle,
      channelName: cleanChannel,
      channelId: cleanChannelId,
      thumbnailUrl: thumbUrl,
      originalUrl: route.originalUrl,
      streamUrl: _resolvedStreamUrl,
      instanceHost: host,
      source: route.platform,
    );
  }

  bool _isArchiveOrgDetailsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return (host == 'archive.org' || host.endsWith('.archive.org')) &&
        uri.pathSegments.length >= 2 &&
        uri.pathSegments.first == 'details' &&
        uri.pathSegments[1].trim().isNotEmpty;
  }

  String? _firstMetadataString(dynamic value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isNotEmpty ? trimmed : null;
    }
    if (value is List && value.isNotEmpty) {
      return _firstMetadataString(value.first);
    }
    return null;
  }

  Future<
      ({
        String? title,
        String? channelName,
        String? channelId,
        String? thumbnailUrl,
        String? instanceHost,
      })> _fetchVideoMetadata(ParsedVideoRoute route) async {
    if (_isArchiveOrgDetailsUrl(route.originalUrl)) {
      return _fetchArchiveOrgMetadata(route.originalUrl);
    }
    switch (route.platform) {
      case VideoPlatform.youtube:
        return _fetchYouTubeMetadata(route);
      case VideoPlatform.dailymotion:
        return _fetchDailymotionMetadata(route);
      case VideoPlatform.peertube:
        return _fetchPeerTubeMetadata(route);
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return (
          title: null,
          channelName: null,
          channelId: null,
          thumbnailUrl: null,
          instanceHost: null,
        );
    }
  }

  String? _extractYouTubeChannelIdFromText(String text) {
    final patterns = <RegExp>[
      RegExp(r'/channel/(UC[a-zA-Z0-9_-]{22})'),
      RegExp(r'"channelId"\s*:\s*"(UC[a-zA-Z0-9_-]{22})"'),
      RegExp(r'"externalId"\s*:\s*"(UC[a-zA-Z0-9_-]{22})"'),
      RegExp(r'itemprop="channelId"\s+content="(UC[a-zA-Z0-9_-]{22})"'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(text);
      final id = match?.group(1);
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  Future<
      ({
        String? title,
        String? channelName,
        String? channelId,
        String? thumbnailUrl,
        String? instanceHost,
      })> _fetchYouTubeMetadata(ParsedVideoRoute route) async {
    final videoId = route.videoId.trim();
    if (videoId.isEmpty) {
      return (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
        instanceHost: null,
      );
    }

    final watchUrl = 'https://www.youtube.com/watch?v=$videoId';
    String? title;
    String? channelName;
    String? channelId;
    String? thumbnailUrl;

    // 1. Public oEmbed (YouTube + noembed fallback)
    final endpoints = <Uri>[
      Uri.https(
        'www.youtube.com',
        '/oembed',
        {'url': watchUrl, 'format': 'json'},
      ),
      Uri.https(
        'noembed.com',
        '/embed',
        {'url': watchUrl},
      ),
    ];

    for (final uri in endpoints) {
      try {
        final res = await http.get(
          uri,
          headers: const {
            'User-Agent': _browserUserAgent,
            'Accept': 'application/json',
          },
        ).timeout(const Duration(seconds: 6));

        if (res.statusCode != 200) continue;
        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) continue;

        final rawTitle = decoded['title']?.toString().trim();
        final rawAuthor = decoded['author_name']?.toString().trim();
        final rawAuthorUrl = decoded['author_url']?.toString().trim() ?? '';
        final rawThumb = decoded['thumbnail_url']?.toString().trim();

        if (rawTitle != null && rawTitle.isNotEmpty) title ??= rawTitle;
        if (rawAuthor != null && rawAuthor.isNotEmpty) {
          channelName ??= rawAuthor;
        }
        if (rawThumb != null && rawThumb.isNotEmpty) thumbnailUrl ??= rawThumb;
        if (rawAuthorUrl.isNotEmpty) {
          channelId ??= _extractYouTubeChannelIdFromText(rawAuthorUrl);
        }
        if (title != null && title.isNotEmpty) break;
      } catch (_) {}
    }

    // 2. Extract UC... channelId from YouTube watch page if oEmbed returned @handle
    if (channelId == null || channelId.isEmpty) {
      try {
        final res = await http.get(
          Uri.parse(watchUrl),
          headers: const {
            'User-Agent': _browserUserAgent,
            'Accept': 'text/html',
          },
        ).timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          channelId = _extractYouTubeChannelIdFromText(res.body);
        }
      } catch (_) {}
    }

    // 3. Invidious mirror fallback for channelId/title/author
    if (channelId == null ||
        channelId.isEmpty ||
        title == null ||
        title.isEmpty) {
      for (final base in _invidiousMetaMirrors) {
        try {
          final uri = Uri.parse('$base/api/v1/videos/$videoId');
          final res = await http.get(
            uri,
            headers: const {
              'User-Agent': _browserUserAgent,
              'Accept': 'application/json',
            },
          ).timeout(const Duration(seconds: 5));
          if (res.statusCode != 200) continue;

          final decoded = jsonDecode(res.body);
          if (decoded is! Map<String, dynamic>) continue;

          final invTitle = decoded['title']?.toString().trim();
          final invAuthor = decoded['author']?.toString().trim();
          final invAuthorId = decoded['authorId']?.toString().trim();
          if (invTitle != null && invTitle.isNotEmpty) title ??= invTitle;
          if (invAuthor != null && invAuthor.isNotEmpty) {
            channelName ??= invAuthor;
          }
          if (invAuthorId != null && invAuthorId.isNotEmpty) {
            channelId ??= invAuthorId;
          }
          if (channelId != null && channelId.isNotEmpty) break;
        } catch (_) {}
      }
    }

    return (
      title: title,
      channelName: channelName,
      channelId: channelId,
      thumbnailUrl: thumbnailUrl,
      instanceHost: null,
    );
  }

  Future<
      ({
        String? title,
        String? channelName,
        String? channelId,
        String? thumbnailUrl,
        String? instanceHost,
      })> _fetchDailymotionMetadata(ParsedVideoRoute route) async {
    final videoId = route.videoId.trim();
    if (videoId.isEmpty) {
      return (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
        instanceHost: null,
      );
    }

    final watchUrl = 'https://www.dailymotion.com/video/$videoId';

    // 1. Public Dailymotion REST API
    try {
      final apiUri = Uri.https(
        'api.dailymotion.com',
        '/video/$videoId',
        {
          'fields':
              'title,owner,owner.screenname,owner.username,thumbnail_480_url',
        },
      );
      final res = await http.get(
        apiUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final title = decoded['title']?.toString().trim();
          final channel =
              (decoded['owner.screenname'] ?? decoded['owner.username'])
                  ?.toString()
                  .trim();
          final channelId =
              (decoded['owner'] ?? decoded['owner.username'])
                  ?.toString()
                  .trim();
          final thumb = decoded['thumbnail_480_url']?.toString().trim();
          if ((title != null && title.isNotEmpty) ||
              (channelId != null && channelId.isNotEmpty)) {
            return (
              title: (title != null && title.isNotEmpty) ? title : null,
              channelName:
                  (channel != null && channel.isNotEmpty) ? channel : null,
              channelId: (channelId != null && channelId.isNotEmpty)
                  ? channelId
                  : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
              instanceHost: 'api.dailymotion.com',
            );
          }
        }
      }
    } catch (_) {}

    // 2. Public Dailymotion oEmbed fallback
    try {
      final oembedUri = Uri.https(
        'www.dailymotion.com',
        '/services/oembed',
        {'url': watchUrl, 'format': 'json'},
      );
      final res = await http.get(
        oembedUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final title = decoded['title']?.toString().trim();
          final author = decoded['author_name']?.toString().trim();
          final authorUrl = decoded['author_url']?.toString().trim() ?? '';
          final authorUri = Uri.tryParse(authorUrl);
          final dmUser = (authorUri != null && authorUri.pathSegments.isNotEmpty)
              ? authorUri.pathSegments.last.trim()
              : null;
          final thumb = decoded['thumbnail_url']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (author != null && author.isNotEmpty) ? author : null,
              channelId: (dmUser != null && dmUser.isNotEmpty) ? dmUser : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
              instanceHost: 'api.dailymotion.com',
            );
          }
        }
      }
    } catch (_) {}

    return (
      title: null,
      channelName: null,
      channelId: null,
      thumbnailUrl: null,
      instanceHost: null,
    );
  }

  Future<
      ({
        String? title,
        String? channelName,
        String? channelId,
        String? thumbnailUrl,
        String? instanceHost,
      })> _fetchPeerTubeMetadata(ParsedVideoRoute route) async {
    final videoId = route.videoId.trim();
    final parsedUri = Uri.tryParse(route.originalUrl);
    final host = (route.instanceHost ?? parsedUri?.host ?? '').trim();
    if (videoId.isEmpty || host.isEmpty) {
      return (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
        instanceHost: null,
      );
    }

    // 1. PeerTube public REST API
    try {
      final apiUri = Uri.https(host, '/api/v1/videos/$videoId');
      final res = await http.get(
        apiUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final title = decoded['name']?.toString().trim();
          final channelMap = decoded['channel'] as Map<String, dynamic>?;
          final accountMap = decoded['account'] as Map<String, dynamic>?;
          final channel = (channelMap?['displayName'] ??
                  accountMap?['displayName'] ??
                  channelMap?['name'])
              ?.toString()
              .trim();
          final channelHandle =
              (channelMap?['name'] ?? channelMap?['uuid'])?.toString().trim();
          final channelHost =
              (channelMap?['host'] ?? accountMap?['host'] ?? host)
                  .toString()
                  .trim();
          final rawThumb = (decoded['thumbnailPath'] ?? decoded['previewPath'])
              ?.toString()
              .trim();
          final thumb = (rawThumb != null && rawThumb.isNotEmpty)
              ? (rawThumb.startsWith('http')
                  ? rawThumb
                  : 'https://$host$rawThumb')
              : null;
          if ((title != null && title.isNotEmpty) ||
              (channelHandle != null && channelHandle.isNotEmpty)) {
            return (
              title: (title != null && title.isNotEmpty) ? title : null,
              channelName:
                  (channel != null && channel.isNotEmpty) ? channel : null,
              channelId: (channelHandle != null && channelHandle.isNotEmpty)
                  ? channelHandle
                  : null,
              thumbnailUrl: thumb,
              instanceHost: channelHost.isNotEmpty ? channelHost : host,
            );
          }
        }
      }
    } catch (_) {}

    // 2. PeerTube oEmbed fallback
    try {
      final oembedUri = Uri.https(
        host,
        '/services/oembed',
        {'url': route.originalUrl},
      );
      final res = await http.get(
        oembedUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final title = decoded['title']?.toString().trim();
          final author = decoded['author_name']?.toString().trim();
          final authorUrl = decoded['author_url']?.toString().trim() ?? '';
          final authorUri = Uri.tryParse(authorUrl);
          final handle =
              (authorUri != null && authorUri.pathSegments.isNotEmpty)
                  ? authorUri.pathSegments.last.trim()
                  : null;
          final thumb = decoded['thumbnail_url']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (author != null && author.isNotEmpty) ? author : null,
              channelId: (handle != null && handle.isNotEmpty) ? handle : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
              instanceHost: host,
            );
          }
        }
      }
    } catch (_) {}

    return (
      title: null,
      channelName: null,
      channelId: null,
      thumbnailUrl: null,
      instanceHost: host,
    );
  }

  Future<
      ({
        String? title,
        String? channelName,
        String? channelId,
        String? thumbnailUrl,
        String? instanceHost,
      })> _fetchArchiveOrgMetadata(String originalUrl) async {
    try {
      final uri = Uri.parse(originalUrl);
      if (uri.pathSegments.length < 2) {
        return (
          title: null,
          channelName: null,
          channelId: null,
          thumbnailUrl: null,
          instanceHost: 'archive.org',
        );
      }
      final identifier = uri.pathSegments[1].trim();
      final metaUri = Uri.https('archive.org', '/metadata/$identifier');
      final res = await http.get(
        metaUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode != 200) {
        return (
          title: null,
          channelName: null,
          channelId: null,
          thumbnailUrl: null,
          instanceHost: 'archive.org',
        );
      }

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final metadata = decoded['metadata'] as Map<String, dynamic>?;
      final title = _firstMetadataString(metadata?['title']) ?? identifier;
      final creator = _firstMetadataString(metadata?['creator']);

      return (
        title: title,
        channelName: creator ?? 'Internet Archive',
        channelId: creator,
        thumbnailUrl: 'https://archive.org/services/img/$identifier',
        instanceHost: 'archive.org',
      );
    } catch (_) {
      return (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
        instanceHost: 'archive.org',
      );
    }
  }

  Future<void> _recordHistory(
    ParsedVideoRoute route, {
    String? title,
    String? channelName,
    String? channelId,
    String? thumbnailUrl,
    String? instanceHost,
  }) async {
    final lib = widget.library;
    if (lib == null) return;

    var finalTitle = title?.trim();
    var finalChannel = channelName?.trim();
    var finalChannelId = channelId?.trim();
    var finalThumb = thumbnailUrl?.trim();
    var finalHost = instanceHost?.trim();

    final needsMetadata = (finalTitle == null || finalTitle.isEmpty) ||
        (finalChannelId == null || finalChannelId.isEmpty);

    if (needsMetadata &&
        (route.platform == VideoPlatform.youtube ||
            route.platform == VideoPlatform.dailymotion ||
            route.platform == VideoPlatform.peertube)) {
      final fetched = await _fetchVideoMetadata(route);
      if ((finalTitle == null || finalTitle.isEmpty) &&
          fetched.title != null &&
          fetched.title!.isNotEmpty) {
        finalTitle = fetched.title;
      }
      if ((finalChannel == null || finalChannel.isEmpty) &&
          fetched.channelName != null &&
          fetched.channelName!.isNotEmpty) {
        finalChannel = fetched.channelName;
      }
      if ((finalChannelId == null || finalChannelId.isEmpty) &&
          fetched.channelId != null &&
          fetched.channelId!.isNotEmpty) {
        finalChannelId = fetched.channelId;
      }
      if ((finalThumb == null || finalThumb.isEmpty) &&
          fetched.thumbnailUrl != null &&
          fetched.thumbnailUrl!.isNotEmpty) {
        finalThumb = fetched.thumbnailUrl;
      }
      if ((finalHost == null || finalHost.isEmpty) &&
          fetched.instanceHost != null &&
          fetched.instanceHost!.isNotEmpty) {
        finalHost = fetched.instanceHost;
      }
    }

    if (finalTitle != null && finalTitle.isNotEmpty) {
      _resolvedTitle = finalTitle;
    }
    if (finalChannel != null && finalChannel.isNotEmpty) {
      _resolvedChannelName = finalChannel;
    }
    if (finalChannelId != null && finalChannelId.isNotEmpty) {
      _resolvedChannelId = finalChannelId;
    }
    if (finalThumb != null && finalThumb.isNotEmpty) {
      _resolvedThumbnailUrl = finalThumb;
    }
    if (finalHost != null && finalHost.isNotEmpty) {
      _resolvedInstanceHost = finalHost;
    }

    try {
      await lib.recordWatch(
        _buildCurrentVideoItem(
          route,
          title: finalTitle,
          channelName: finalChannel,
          channelId: finalChannelId,
          thumbnailUrl: finalThumb,
          instanceHost: finalHost,
        ),
      );
    } catch (_) {}
  }

  Future<void> _toggleBookmark() async {
    final lib = widget.library;
    final raw = _urlController.text.trim();
    if (lib == null || raw.isEmpty) return;

    final route = _activeRoute ?? PlayerRouter.parseUrl(raw);
    final targetUrl = route.originalUrl.isNotEmpty ? route.originalUrl : raw;
    final alreadySaved = lib.isBookmarked(targetUrl);

    if (alreadySaved) {
      await lib.removeBookmark(targetUrl);
    } else {
      String? title = _resolvedTitle;
      String? channelName = _resolvedChannelName;
      String? channelId = _resolvedChannelId;
      String? thumbnailUrl = _resolvedThumbnailUrl;
      String? instanceHost = _resolvedInstanceHost;

      if (title == null || title.trim().isEmpty) {
        final fetched = await _fetchVideoMetadata(route);
        title = fetched.title;
        channelName ??= fetched.channelName;
        channelId ??= fetched.channelId;
        thumbnailUrl ??= fetched.thumbnailUrl;
        instanceHost ??= fetched.instanceHost;
      }

      await lib.addBookmark(
        _buildCurrentVideoItem(
          route,
          title: title,
          channelName: channelName,
          channelId: channelId,
          thumbnailUrl: thumbnailUrl,
          instanceHost: instanceHost,
        ),
      );
    }

    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          alreadySaved
              ? 'Removed from Library bookmarks'
              : 'Saved to Library bookmarks',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _toggleFavoriteChannel() async {
    final lib = widget.library;
    final raw = _urlController.text.trim();
    if (lib == null || raw.isEmpty || _isTogglingFavorite) return;

    final route = _activeRoute ?? PlayerRouter.parseUrl(raw);
    final isArchiveOrg = _isArchiveOrgDetailsUrl(route.originalUrl);
    final effectivePlatform =
        isArchiveOrg ? VideoPlatform.directStream : route.platform;

    setState(() => _isTogglingFavorite = true);

    try {
      String? channelId = _resolvedChannelId?.trim();
      String? channelName = _resolvedChannelName?.trim();
      String? instanceHost =
          (_resolvedInstanceHost ?? route.instanceHost)?.trim();

      if (channelId == null || channelId.isEmpty) {
        final fetched = await _fetchVideoMetadata(route);
        if (fetched.channelId != null && fetched.channelId!.isNotEmpty) {
          channelId = fetched.channelId!.trim();
          _resolvedChannelId = channelId;
        }
        if ((channelName == null || channelName.isEmpty) &&
            fetched.channelName != null &&
            fetched.channelName!.isNotEmpty) {
          channelName = fetched.channelName!.trim();
          _resolvedChannelName = channelName;
        }
        if ((instanceHost == null || instanceHost.isEmpty) &&
            fetched.instanceHost != null &&
            fetched.instanceHost!.isNotEmpty) {
          instanceHost = fetched.instanceHost!.trim();
          _resolvedInstanceHost = instanceHost;
        }
        if (_resolvedTitle == null &&
            fetched.title != null &&
            fetched.title!.isNotEmpty) {
          _resolvedTitle = fetched.title;
        }
      }

      if (channelId == null || channelId.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not identify a channel for this video link.'),
            duration: Duration(seconds: 3),
          ),
        );
        return;
      }

      final displayName = (channelName != null && channelName.isNotEmpty)
          ? channelName
          : channelId;

      final favorite = FavoriteChannel(
        id: FavoriteChannel.buildId(
          platform: effectivePlatform,
          channelId: channelId,
          instanceHost: instanceHost,
        ),
        name: displayName,
        channelId: channelId,
        platform: effectivePlatform,
        instanceHost:
            (instanceHost != null && instanceHost.isNotEmpty)
                ? instanceHost
                : null,
      );

      final isNowFavorite = await lib.toggleFavoriteChannel(favorite);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isNowFavorite
                ? '★ Favorited "$displayName" — new uploads will surface in Feed'
                : 'Removed "$displayName" from favorite channels',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isTogglingFavorite = false);
      }
    }
  }

  Future<void> _loadUrl(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return;

    final route = PlayerRouter.parseUrl(trimmed);
    final isArchiveOrg = route.platform == VideoPlatform.unknown &&
        _isArchiveOrgDetailsUrl(route.originalUrl);
    final nonce = ++_loadNonce;

    setState(() {
      _activeRoute = route;
      _resolvedStreamUrl = null;
      _resolvedTitle = null;
      _resolvedChannelName = null;
      _resolvedChannelId = null;
      _resolvedThumbnailUrl = null;
      _resolvedInstanceHost = route.instanceHost;
      _restrictionMessage = null;
      _restrictionUrl = null;
      _isResolving = route.platform == VideoPlatform.peertube ||
          route.platform == VideoPlatform.dailymotion ||
          isArchiveOrg;
    });

    if (route.platform == VideoPlatform.youtube) {
      await _recordHistory(route);
      if (mounted && nonce == _loadNonce) setState(() {});
      return;
    }

    if (route.platform == VideoPlatform.directStream) {
      setState(() => _resolvedStreamUrl = route.originalUrl);
      await _recordHistory(route);
      if (mounted && nonce == _loadNonce) setState(() {});
      return;
    }

    if (route.platform == VideoPlatform.peertube) {
      await _resolvePeerTube(route, nonce);
      return;
    }

    if (route.platform == VideoPlatform.dailymotion) {
      await _resolveDailymotion(route, nonce);
      return;
    }

    if (isArchiveOrg) {
      await _resolveArchiveOrg(route, nonce);
      return;
    }

    setState(() {
      _isResolving = false;
      _restrictionUrl = route.originalUrl;
      _restrictionMessage =
          'This link format is not supported for in-app playback. Tap Open in Browser to watch externally.';
    });
  }

  Future<void> _resolveArchiveOrg(ParsedVideoRoute route, int nonce) async {
    try {
      final uri = Uri.parse(route.originalUrl);
      final identifier = uri.pathSegments[1].trim();
      final metaUri = Uri.https('archive.org', '/metadata/$identifier');
      final res = await http.get(
        metaUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode != 200) {
        throw Exception('Internet Archive API returned HTTP ${res.statusCode}');
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final metadata = data['metadata'] as Map<String, dynamic>?;
      final title = _firstMetadataString(metadata?['title']) ?? identifier;
      final creatorRaw = _firstMetadataString(metadata?['creator']);
      final creator = creatorRaw ?? 'Internet Archive';
      final thumbUrl = 'https://archive.org/services/img/$identifier';

      final files = data['files'] as List<dynamic>? ?? const [];
      String? mp4File;
      for (final entry in files) {
        if (entry is! Map<String, dynamic>) continue;
        final name = entry['name']?.toString() ?? '';
        final lower = name.toLowerCase();
        if (lower.endsWith('.mp4')) {
          mp4File = name;
          if (!lower.contains('.ia.mp4')) break;
        }
      }

      if (mp4File == null || mp4File.isEmpty) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'No direct MP4 stream was found for this Internet Archive item. Tap Open in Browser to view externally.';
        });
        return;
      }

      final encodedFile = mp4File
          .split('/')
          .map(Uri.encodeComponent)
          .join('/');
      final streamUrl = 'https://archive.org/download/$identifier/$encodedFile';

      setState(() {
        _isResolving = false;
        _resolvedStreamUrl = streamUrl;
      });
      await _recordHistory(
        ParsedVideoRoute(
          platform: VideoPlatform.directStream,
          originalUrl: route.originalUrl,
          videoId: identifier,
          instanceHost: 'archive.org',
        ),
        title: title,
        channelName: creator,
        channelId: creatorRaw,
        thumbnailUrl: thumbUrl,
        instanceHost: 'archive.org',
      );
      if (mounted && nonce == _loadNonce) setState(() {});
    } catch (_) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Could not load this Internet Archive video inside Usher. Tap Open in Browser to watch externally.';
      });
    }
  }

  Future<void> _resolvePeerTube(ParsedVideoRoute route, int nonce) async {
    try {
      final uri = Uri.parse(route.originalUrl);
      final videoId = route.videoId;
      if (videoId.isEmpty) {
        throw Exception('Missing PeerTube video ID');
      }

      final apiUri = Uri.parse('https://${uri.host}/api/v1/videos/$videoId');
      final res = await http.get(
        apiUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode == 401 || res.statusCode == 403 || res.statusCode == 451) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'This PeerTube instance blocked third-party embed access (HTTP ${res.statusCode}).';
        });
        return;
      }

      if (res.statusCode != 200) {
        throw Exception('PeerTube API returned HTTP ${res.statusCode}');
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final title = data['name']?.toString().trim();
      final channelMap = data['channel'] as Map<String, dynamic>?;
      final accountMap = data['account'] as Map<String, dynamic>?;
      final channelName = (channelMap?['displayName'] ??
              accountMap?['displayName'] ??
              channelMap?['name'])
          ?.toString()
          .trim();
      final channelId =
          (channelMap?['name'] ?? channelMap?['uuid'])?.toString().trim();
      final channelHost =
          (channelMap?['host'] ?? accountMap?['host'] ?? uri.host)
              .toString()
              .trim();
      final rawThumb =
          (data['thumbnailPath'] ?? data['previewPath'])?.toString().trim();
      final thumbUrl = (rawThumb != null && rawThumb.isNotEmpty)
          ? (rawThumb.startsWith('http')
              ? rawThumb
              : 'https://${uri.host}$rawThumb')
          : null;
      String? streamUrl;

      final streamingPlaylists =
          data['streamingPlaylists'] as List<dynamic>? ?? const [];
      if (streamingPlaylists.isNotEmpty) {
        final first = streamingPlaylists.first as Map<String, dynamic>;
        streamUrl = first['playlistUrl']?.toString();
      }

      if (streamUrl == null || streamUrl.isEmpty) {
        final files = data['files'] as List<dynamic>? ?? const [];
        if (files.isNotEmpty) {
          final firstFile = files.first as Map<String, dynamic>;
          streamUrl = firstFile['fileUrl']?.toString();
        }
      }

      if (streamUrl == null || streamUrl.isEmpty) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'No direct playable stream was exposed for this PeerTube video.';
        });
        return;
      }

      setState(() {
        _isResolving = false;
        _resolvedStreamUrl = streamUrl;
      });
      await _recordHistory(
        route,
        title: title,
        channelName: channelName,
        channelId: channelId,
        thumbnailUrl: thumbUrl,
        instanceHost: channelHost.isNotEmpty ? channelHost : uri.host,
      );
      if (mounted && nonce == _loadNonce) setState(() {});
    } catch (_) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Could not load this PeerTube stream inside Usher. Tap Open in Browser to watch externally.';
      });
    }
  }

  Future<void> _resolveDailymotion(ParsedVideoRoute route, int nonce) async {
    try {
      final videoId = route.videoId;
      if (videoId.isEmpty) {
        throw Exception('Missing Dailymotion video ID');
      }

      final metaUri = Uri.parse(
        'https://www.dailymotion.com/player/metadata/video/$videoId',
      );
      final res = await http.get(
        metaUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Referer': 'https://www.dailymotion.com/',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode != 200) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'Dailymotion blocked third-party metadata access (HTTP ${res.statusCode}).';
        });
        return;
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['error'] != null) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'This Dailymotion video is geo-restricted or disabled for third-party playback.';
        });
        return;
      }

      final title = data['title']?.toString().trim();
      final ownerMap = data['owner'] as Map<String, dynamic>?;
      final channelName = (ownerMap?['screenname'] ?? ownerMap?['username'])
          ?.toString()
          .trim();
      final channelId =
          (ownerMap?['id'] ?? ownerMap?['username'])?.toString().trim();
      final posters = data['posters'] as Map<String, dynamic>?;
      final thumbUrl = (posters?['480'] ??
              posters?['720'] ??
              posters?['360'] ??
              data['poster_url'])
          ?.toString()
          .trim();
      final qualities = data['qualities'] as Map<String, dynamic>? ?? const {};
      final autoList = qualities['auto'] as List<dynamic>? ?? const [];
      String? hlsUrl;

      for (final entry in autoList) {
        if (entry is Map<String, dynamic>) {
          final url = entry['url']?.toString() ?? '';
          if (url.isNotEmpty) {
            hlsUrl = url;
            break;
          }
        }
      }

      if (hlsUrl == null || hlsUrl.isEmpty) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'No embeddable Dailymotion stream was returned for this video.';
        });
        return;
      }

      setState(() {
        _isResolving = false;
        _resolvedStreamUrl = hlsUrl;
      });
      await _recordHistory(
        route,
        title: title,
        channelName: channelName,
        channelId: channelId,
        thumbnailUrl: thumbUrl,
        instanceHost: 'api.dailymotion.com',
      );
      if (mounted && nonce == _loadNonce) setState(() {});
    } catch (_) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Could not load this Dailymotion video inside Usher. Tap Open in Browser to watch externally.';
      });
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() => _urlController.text = text);
  }

  Widget _buildPlayerStage() {
    if (_restrictionUrl != null) {
      return PlaybackRestrictionOverlay(
        externalUrl: _restrictionUrl!,
        message: _restrictionMessage ??
            'This video could not start inside Usher. Tap Open in Browser to watch externally.',
        onDismiss: () {
          setState(() {
            _restrictionUrl = null;
            _restrictionMessage = null;
            _activeRoute = null;
            _resolvedStreamUrl = null;
          });
        },
      );
    }

    if (_isResolving) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: const CircularProgressIndicator(color: Colors.amber),
      );
    }

    final route = _activeRoute;
    if (route == null) {
      return Container(
        color: const Color(0xFF0E0E0E),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: const Text(
          'Paste any YouTube, PeerTube, Dailymotion, or direct stream URL below.',
          textAlign: TextAlign.justify,
          style: TextStyle(
            color: Colors.white70,
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
      );
    }

    if (route.platform == VideoPlatform.youtube && route.videoId.isNotEmpty) {
      return PrivacyYtPlayer(
        key: ValueKey('yt_${route.videoId}_$_loadNonce'),
        videoId: route.videoId,
      );
    }

    if (_resolvedStreamUrl != null && _resolvedStreamUrl!.isNotEmpty) {
      return NativeStreamPlayer(
        key: ValueKey('native_${_resolvedStreamUrl}_$_loadNonce'),
        streamUrl: _resolvedStreamUrl!,
        originalUrl: route.originalUrl,
      );
    }

    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: const Text(
        'Ready to play',
        style: TextStyle(color: Colors.white54),
      ),
    );
  }

  void _syncSystemUiMode(bool immersive) {
    if (!widget.isActiveTab) {
      _isImmersiveUi = null;
      return;
    }
    if (_isImmersiveUi == immersive) return;
    _isImmersiveUi = immersive;
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
    if (_isImmersiveUi == true) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final isLandscapeFullscreen =
        widget.isActiveTab && orientation == Orientation.landscape;
    _syncSystemUiMode(isLandscapeFullscreen);

    final currentText = _urlController.text.trim();
    final parsedCurrent =
        currentText.isNotEmpty ? PlayerRouter.parseUrl(currentText) : null;
    final checkUrl = parsedCurrent?.originalUrl ?? '';
    final isBookmarked = widget.library != null &&
        checkUrl.isNotEmpty &&
        widget.library!.isBookmarked(checkUrl);

    final activePlatform = parsedCurrent != null
        ? (_isArchiveOrgDetailsUrl(parsedCurrent.originalUrl)
            ? VideoPlatform.directStream
            : parsedCurrent.platform)
        : VideoPlatform.unknown;
    final isFavoriteChannel = widget.library != null &&
        currentText.isNotEmpty &&
        widget.library!.isFavoriteChannel(
          platform: activePlatform,
          channelId: _resolvedChannelId,
          channelName: _resolvedChannelName,
          instanceHost: _resolvedInstanceHost ?? parsedCurrent?.instanceHost,
        );

    return Scaffold(
      backgroundColor:
          isLandscapeFullscreen ? Colors.black : const Color(0xFF121212),
      resizeToAvoidBottomInset: !isLandscapeFullscreen,
      appBar: isLandscapeFullscreen
          ? null
          : AppBar(
              title: const Text('Usher'),
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final double stageHeight = isLandscapeFullscreen
              ? constraints.maxHeight
              : (constraints.maxWidth * 9 / 16).clamp(
                  0.0,
                  constraints.maxHeight,
                );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: constraints.maxWidth,
                height: stageHeight,
                child: _buildPlayerStage(),
              ),
              if (!isLandscapeFullscreen)
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _urlController,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Paste video URL here...',
                            hintStyle: const TextStyle(color: Colors.white38),
                            filled: true,
                            fillColor: const Color(0xFF1E1E1E),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Paste link',
                                  icon: const Icon(
                                    Icons.content_paste,
                                    color: Colors.amber,
                                    size: 19,
                                  ),
                                  onPressed: _pasteFromClipboard,
                                ),
                                if (_urlController.text.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Clear',
                                    icon: const Icon(
                                      Icons.close,
                                      color: Colors.white54,
                                      size: 19,
                                    ),
                                    onPressed: () {
                                      setState(() => _urlController.clear());
                                    },
                                  ),
                              ],
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                          onSubmitted: _loadUrl,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: () => _loadUrl(_urlController.text),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: const Text(
                                  'Play',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.amber,
                                  foregroundColor: Colors.black,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 13),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                            if (widget.library != null) ...[
                              const SizedBox(width: 8),
                              Tooltip(
                                message: isFavoriteChannel
                                    ? 'Unstar Favorite Channel'
                                    : 'Favorite Channel',
                                child: SizedBox(
                                  height: 46,
                                  width: 46,
                                  child: OutlinedButton(
                                    onPressed: (currentText.isEmpty ||
                                            _isTogglingFavorite)
                                        ? null
                                        : _toggleFavoriteChannel,
                                    style: OutlinedButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      backgroundColor: isFavoriteChannel
                                          ? Colors.amber.withValues(alpha: 0.14)
                                          : null,
                                      side: BorderSide(
                                        color: isFavoriteChannel
                                            ? Colors.amber
                                            : Colors.white24,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: _isTogglingFavorite
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.amber,
                                            ),
                                          )
                                        : Icon(
                                            isFavoriteChannel
                                                ? Icons.star_rounded
                                                : Icons.star_border_rounded,
                                            color: isFavoriteChannel
                                                ? Colors.amber
                                                : Colors.white70,
                                            size: 22,
                                          ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed:
                                    currentText.isEmpty ? null : _toggleBookmark,
                                icon: Icon(
                                  isBookmarked
                                      ? Icons.bookmark
                                      : Icons.bookmark_border,
                                  color: isBookmarked
                                      ? Colors.amber
                                      : Colors.white70,
                                  size: 20,
                                ),
                                label: Text(
                                  isBookmarked ? 'Bookmarked' : 'Bookmark',
                                  style: TextStyle(
                                    color: isBookmarked
                                        ? Colors.amber
                                        : Colors.white70,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(
                                    color: isBookmarked
                                        ? Colors.amber
                                        : Colors.white24,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 13,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
// ============================================================================
// END OF FILE — Reply "done" after saving this in Notepad
// ============================================================================