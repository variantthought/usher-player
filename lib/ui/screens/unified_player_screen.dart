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

  late final TextEditingController _urlController;
  ParsedVideoRoute? _activeRoute;
  String? _resolvedStreamUrl;
  String? _resolvedTitle;
  String? _resolvedChannelName;
  String? _resolvedThumbnailUrl;
  bool _isResolving = false;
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
    String? thumbnailUrl,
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

    final resolvedThumb = thumbnailUrl?.trim();
    final thumbUrl = (resolvedThumb != null && resolvedThumb.isNotEmpty)
        ? resolvedThumb
        : (route.platform == VideoPlatform.youtube && route.videoId.isNotEmpty
            ? 'https://i.ytimg.com/vi/${route.videoId}/hqdefault.jpg'
            : '');

    final parsedUri = Uri.tryParse(route.originalUrl);
    final host = route.instanceHost ??
        ((parsedUri != null && parsedUri.host.isNotEmpty)
            ? parsedUri.host
            : null);

    return VideoItem(
      id: '${label.toLowerCase()}_${route.videoId.isNotEmpty ? route.videoId : route.originalUrl.hashCode}',
      title: cleanTitle,
      channelName: cleanChannel,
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

  Future<({String? title, String? channelName, String? thumbnailUrl})>
      _fetchVideoMetadata(ParsedVideoRoute route) async {
    switch (route.platform) {
      case VideoPlatform.youtube:
        return _fetchYouTubeMetadata(route);
      case VideoPlatform.dailymotion:
        return _fetchDailymotionMetadata(route);
      case VideoPlatform.peertube:
        return _fetchPeerTubeMetadata(route);
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return (title: null, channelName: null, thumbnailUrl: null);
    }
  }

  Future<({String? title, String? channelName, String? thumbnailUrl})>
      _fetchYouTubeMetadata(ParsedVideoRoute route) async {
    final videoId = route.videoId.trim();
    if (videoId.isEmpty) {
      return (title: null, channelName: null, thumbnailUrl: null);
    }

    final watchUrl = 'https://www.youtube.com/watch?v=$videoId';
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

        final title = decoded['title']?.toString().trim();
        final author = decoded['author_name']?.toString().trim();
        final thumb = decoded['thumbnail_url']?.toString().trim();
        if (title != null && title.isNotEmpty) {
          return (
            title: title,
            channelName: (author != null && author.isNotEmpty) ? author : null,
            thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
          );
        }
      } catch (_) {}
    }

    return (title: null, channelName: null, thumbnailUrl: null);
  }

  Future<({String? title, String? channelName, String? thumbnailUrl})>
      _fetchDailymotionMetadata(ParsedVideoRoute route) async {
    final videoId = route.videoId.trim();
    if (videoId.isEmpty) {
      return (title: null, channelName: null, thumbnailUrl: null);
    }

    final watchUrl = 'https://www.dailymotion.com/video/$videoId';

    // 1. Public Dailymotion REST API
    try {
      final apiUri = Uri.https(
        'api.dailymotion.com',
        '/video/$videoId',
        {'fields': 'title,owner.screenname,owner.username,thumbnail_480_url'},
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
          final channel = (decoded['owner.screenname'] ??
                  decoded['owner.username'])
              ?.toString()
              .trim();
          final thumb = decoded['thumbnail_480_url']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (channel != null && channel.isNotEmpty) ? channel : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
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
          final thumb = decoded['thumbnail_url']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (author != null && author.isNotEmpty) ? author : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
            );
          }
        }
      }
    } catch (_) {}

    return (title: null, channelName: null, thumbnailUrl: null);
  }

  Future<({String? title, String? channelName, String? thumbnailUrl})>
      _fetchPeerTubeMetadata(ParsedVideoRoute route) async {
    final videoId = route.videoId.trim();
    final parsedUri = Uri.tryParse(route.originalUrl);
    final host = (route.instanceHost ?? parsedUri?.host ?? '').trim();
    if (videoId.isEmpty || host.isEmpty) {
      return (title: null, channelName: null, thumbnailUrl: null);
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
          final rawThumb = (decoded['thumbnailPath'] ?? decoded['previewPath'])
              ?.toString()
              .trim();
          final thumb = (rawThumb != null && rawThumb.isNotEmpty)
              ? (rawThumb.startsWith('http')
                  ? rawThumb
                  : 'https://$host$rawThumb')
              : null;
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (channel != null && channel.isNotEmpty) ? channel : null,
              thumbnailUrl: thumb,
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
          final thumb = decoded['thumbnail_url']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (author != null && author.isNotEmpty) ? author : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
            );
          }
        }
      }
    } catch (_) {}

    return (title: null, channelName: null, thumbnailUrl: null);
  }

  Future<void> _recordHistory(
    ParsedVideoRoute route, {
    String? title,
    String? channelName,
    String? thumbnailUrl,
  }) async {
    final lib = widget.library;
    if (lib == null) return;

    var finalTitle = title?.trim();
    var finalChannel = channelName?.trim();
    var finalThumb = thumbnailUrl?.trim();

    if ((finalTitle == null || finalTitle.isEmpty) &&
        (route.platform == VideoPlatform.youtube ||
            route.platform == VideoPlatform.dailymotion ||
            route.platform == VideoPlatform.peertube)) {
      final fetched = await _fetchVideoMetadata(route);
      if (fetched.title != null && fetched.title!.isNotEmpty) {
        finalTitle = fetched.title;
      }
      if ((finalChannel == null || finalChannel.isEmpty) &&
          fetched.channelName != null &&
          fetched.channelName!.isNotEmpty) {
        finalChannel = fetched.channelName;
      }
      if ((finalThumb == null || finalThumb.isEmpty) &&
          fetched.thumbnailUrl != null &&
          fetched.thumbnailUrl!.isNotEmpty) {
        finalThumb = fetched.thumbnailUrl;
      }
    }

    if (finalTitle != null && finalTitle.isNotEmpty) {
      _resolvedTitle = finalTitle;
    }
    if (finalChannel != null && finalChannel.isNotEmpty) {
      _resolvedChannelName = finalChannel;
    }
    if (finalThumb != null && finalThumb.isNotEmpty) {
      _resolvedThumbnailUrl = finalThumb;
    }

    try {
      await lib.recordWatch(
        _buildCurrentVideoItem(
          route,
          title: finalTitle,
          channelName: finalChannel,
          thumbnailUrl: finalThumb,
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
      String? thumbnailUrl = _resolvedThumbnailUrl;

      if (title == null || title.trim().isEmpty) {
        final fetched = await _fetchVideoMetadata(route);
        title = fetched.title;
        channelName ??= fetched.channelName;
        thumbnailUrl ??= fetched.thumbnailUrl;
      }

      await lib.addBookmark(
        _buildCurrentVideoItem(
          route,
          title: title,
          channelName: channelName,
          thumbnailUrl: thumbnailUrl,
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
      _resolvedThumbnailUrl = null;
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
      final creator = _firstMetadataString(metadata?['creator']) ??
          'Internet Archive';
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
        thumbnailUrl: thumbUrl,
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
        thumbnailUrl: thumbUrl,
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
        thumbnailUrl: thumbUrl,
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
    final checkUrl = currentText.isNotEmpty
        ? PlayerRouter.parseUrl(currentText).originalUrl
        : '';
    final isBookmarked = widget.library != null &&
        checkUrl.isNotEmpty &&
        widget.library!.isBookmarked(checkUrl);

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
                              const SizedBox(width: 10),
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
                                    horizontal: 14,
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