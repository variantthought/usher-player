import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/video_item.dart';
import '../../core/services/source_health.dart';
import '../../core/storage/local_library.dart';
import '../../providers/peertube_provider.dart';
import '../widgets/info_button.dart';
import '../widgets/usher_network_thumbnail.dart';
import '../widgets/web_edition_label.dart';
import '../widgets/web_full_tab_close_button.dart';
import 'server_login_screen.dart';

class LibraryScreen extends StatefulWidget {
  final LocalLibrary library;
  final PeerTubeProvider peerTubeProvider;
  final ValueChanged<VideoItem> onPlayVideo;
  final VoidCallback? onPreferencesChanged;

  const LibraryScreen({
    super.key,
    required this.library,
    required this.peerTubeProvider,
    required this.onPlayVideo,
    this.onPreferencesChanged,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

/// Shown when Odysee is turned on, and under its switch.
final String odyseeWarning = isHostedWeb
    ? "Odysee's feed is not available on the web version. "
        'You can still paste an Odysee link.'
    : 'Odysee videos can be slow to start, and some may not play.';

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _initLibrary();
  }

  Future<void> _initLibrary() async {
    await widget.library.init();
    if (!mounted) return;
    setState(() => _isLoading = false);
  }

  Future<void> _toggleBookmark(VideoItem item) async {
    await widget.library.toggleBookmark(item);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
  }

  Future<void> _clearHistory() async {
    await widget.library.clearHistory();
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Watch history cleared.')),
    );
  }

  Future<void> _exportBackupToClipboard() async {
    final jsonString = widget.library.exportToJsonString();
    await Clipboard.setData(ClipboardData(text: jsonString));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Library JSON backup copied to clipboard.'),
      ),
    );
  }

  Future<void> _showImportDialog() async {
    final importController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E1E1E),
          title: const Text(
            'Import Library JSON',
            style: TextStyle(color: Colors.white),
          ),
          content: TextField(
            controller: importController,
            maxLines: 8,
            style: const TextStyle(color: Colors.white, fontSize: 12),
            decoration: InputDecoration(
              hintText: 'Paste exported Usher JSON backup here...',
              hintStyle: const TextStyle(color: Colors.white38),
              filled: true,
              fillColor: const Color(0xFF121212),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Merge Backup'),
            ),
          ],
        );
      },
    );

    if (confirmed == true && importController.text.trim().isNotEmpty) {
      try {
        await widget.library.importFromJsonString(
          importController.text.trim(),
          merge: true,
        );
        if (!mounted) return;
        setState(() {});
        widget.onPreferencesChanged?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Library backup imported.')),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid JSON backup: $e')),
        );
      }
    }
    importController.dispose();
  }

  Future<void> _setDefaultStartTab(String tab) async {
    await widget.library.setDefaultStartTab(tab);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tab == LocalLibrary.startTabPlayer
              ? 'Default start tab set to Player.'
              : 'Default start tab set to Feed.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _setAutoCaptions(bool enabled) async {
    await widget.library.setAutoCaptionsEnabled(enabled);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled
              ? 'Closed captions will load automatically.'
              : 'Automatic closed captions turned off.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _setBuzzSeedEnabled(bool enabled) async {
    await widget.library.setBuzzSeedEnabled(enabled);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled
              ? 'Cold-start buzz topic seeding enabled.'
              : 'Cold-start buzz topic seeding turned off (using local presets).',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _setIncludeShorts(bool include) async {
    await widget.library.setIncludeShorts(include);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          include
              ? 'Shorts (≤ 60s) will appear in Feed.'
              : 'Shorts (≤ 60s) hidden from Feed.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _setHideWatchedInFeed(bool hide) async {
    await widget.library.setHideWatchedInFeed(hide);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          hide
              ? 'Watched videos hidden from Feed.'
              : 'Watched videos will appear in Feed.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _setProviderEnabled(String key, bool enabled) async {
    await widget.library.setProviderEnabled(key, enabled);
    if (!mounted) return;
    setState(() {});
    if (key == 'odysee' && enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(odyseeWarning),
          duration: const Duration(seconds: 6),
        ),
      );
    }
    widget.onPreferencesChanged?.call();
  }

  Widget _buildProviderSwitchTile({
    required String providerKey,
    required String title,
    String? subtitle,
  }) {
    final enabled = widget.library.isProviderEnabled(providerKey);
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      activeThumbColor: Colors.amber,
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
            )
          : null,
      value: enabled,
      onChanged: (val) => _setProviderEnabled(providerKey, val),
    );
  }

  Widget _buildSourceHealthCard() {
    final log = widget.library.sourceHealthLog;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Source Health',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'When a source gave no videos, and why. Stays on this device.',
            style: TextStyle(color: Colors.white60, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          Text(
            log.isEmpty ? 'No problems recorded.' : log.take(8).join('\n'),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              height: 1.5,
            ),
          ),
          if (log.isNotEmpty)
            Row(
              children: [
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: log.join('\n')));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Source Health copied')),
                    );
                  },
                  child: const Text('Copy'),
                ),
                TextButton(
                  onPressed: () async {
                    await widget.library.clearSourceHealth();
                    if (mounted) setState(() {});
                  },
                  child: const Text('Clear'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _removeBoostedTopic(String topic) async {
    await widget.library.removeBoostedTopic(topic);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
  }

  Future<void> _removeDislikedTopic(String topic) async {
    await widget.library.removeDislikedTopic(topic);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
  }

  Future<void> _unblockChannel(BlockedChannel channel) async {
    await widget.library.unblockChannel(channel.id);
    if (!mounted) return;
    setState(() {});
    widget.onPreferencesChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Unblocked "${channel.name}".'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _formatDuration(Duration? d) {
    if (d == null) return '';
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  Widget _buildLibraryGridCard(VideoItem item) {
    final bookmarked = widget.library.isBookmarked(item.originalUrl);
    final durationLabel = _formatDuration(item.duration);
    final thumbUrl = item.thumbnailUrl?.trim() ?? '';

    return Card(
      color: const Color(0xFF1A1A1A),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: () => widget.onPlayVideo(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  UsherNetworkThumbnail(
                    thumbnailUrl: thumbUrl,
                    originalUrl: item.originalUrl,
                    fit: BoxFit.cover,
                    placeholder: Container(
                      color: const Color(0xFF262626),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.play_circle_outline,
                        color: Colors.white38,
                        size: 40,
                      ),
                    ),
                  ),
                  if (durationLabel.isNotEmpty)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          durationLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              item.channelName,
                              item.source.name.toUpperCase(),
                              if (widget.library.isNotFinished(item))
                                'not finished',
                            ].join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        bookmarked ? Icons.bookmark : Icons.bookmark_border,
                        color: bookmarked ? Colors.amber : Colors.white54,
                      ),
                      tooltip: bookmarked ? 'Remove Bookmark' : 'Bookmark',
                      onPressed: () => _toggleBookmark(item),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoList(List<VideoItem> items, {required bool isHistoryTab}) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          isHistoryTab
              ? 'No videos watched yet.'
              : 'No bookmarked videos yet.',
          style: const TextStyle(color: Colors.white38, fontSize: 14),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (maxWidth < 600) {
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = items[index];
              final bookmarked = widget.library.isBookmarked(item.originalUrl);
              final durationLabel = _formatDuration(item.duration);

              return Card(
                color: const Color(0xFF1E1E1E),
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: 88,
                      height: 50,
                      color: Colors.black,
                      child: UsherNetworkThumbnail(
                        thumbnailUrl: item.thumbnailUrl,
                        originalUrl: item.originalUrl,
                        fit: BoxFit.cover,
                        placeholder: const Icon(
                          Icons.play_circle_outline,
                          color: Colors.white54,
                        ),
                      ),
                    ),
                  ),
                  title: Text(
                    item.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    [
                      item.channelName,
                      item.source.name.toUpperCase(),
                      if (durationLabel.isNotEmpty) durationLabel,
                      if (widget.library.isNotFinished(item)) 'not finished',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: Icon(
                      bookmarked ? Icons.bookmark : Icons.bookmark_border,
                      color: bookmarked ? Colors.amber : Colors.white54,
                    ),
                    tooltip: bookmarked ? 'Remove Bookmark' : 'Bookmark',
                    onPressed: () => _toggleBookmark(item),
                  ),
                  onTap: () => widget.onPlayVideo(item),
                ),
              );
            },
          );
        }

        const maxGridWidth = 1680.0;
        const horizontalPadding = 16.0;
        const crossAxisSpacing = 14.0;
        const mainAxisSpacing = 14.0;
        final effectiveWidth =
            maxWidth > maxGridWidth ? maxGridWidth : maxWidth;
        final crossAxisCount = maxWidth >= 1480
            ? 4
            : (maxWidth >= 1100 ? 3 : 2);
        final cardWidth = (effectiveWidth -
                horizontalPadding * 2 -
                crossAxisSpacing * (crossAxisCount - 1)) /
            crossAxisCount;
        final mainAxisExtent = (cardWidth * 9 / 16) + 92.0;

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: maxGridWidth),
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(
                horizontalPadding,
                14,
                horizontalPadding,
                20,
              ),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                crossAxisSpacing: crossAxisSpacing,
                mainAxisSpacing: mainAxisSpacing,
                mainAxisExtent: mainAxisExtent,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                return _buildLibraryGridCard(items[index]);
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreferencesTab() {
    final startTab = widget.library.defaultStartTab;
    final boostedTopics = widget.library.boostedTopics;
    final dislikedTopics = widget.library.dislikedTopics;
    final blockedChannels = widget.library.blockedChannels;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // 1. Default Start Tab: Feed / Player
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Default Start Tab',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Choose which tab opens on normal app launch. Shared external links always open directly in Player.',
                style: TextStyle(color: Colors.white60, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: const SizedBox(
                        width: double.infinity,
                        child: Text('Feed', textAlign: TextAlign.center),
                      ),
                      selected: startTab == LocalLibrary.startTabFeed,
                      selectedColor: Colors.amber,
                      backgroundColor: const Color(0xFF242424),
                      labelStyle: TextStyle(
                        color: startTab == LocalLibrary.startTabFeed
                            ? Colors.black
                            : Colors.white70,
                        fontWeight: FontWeight.w700,
                      ),
                      side: BorderSide(
                        color: startTab == LocalLibrary.startTabFeed
                            ? Colors.amber
                            : Colors.white12,
                      ),
                      onSelected: (_) =>
                          _setDefaultStartTab(LocalLibrary.startTabFeed),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ChoiceChip(
                      label: const SizedBox(
                        width: double.infinity,
                        child: Text('Player', textAlign: TextAlign.center),
                      ),
                      selected: startTab == LocalLibrary.startTabPlayer,
                      selectedColor: Colors.amber,
                      backgroundColor: const Color(0xFF242424),
                      labelStyle: TextStyle(
                        color: startTab == LocalLibrary.startTabPlayer
                            ? Colors.black
                            : Colors.white70,
                        fontWeight: FontWeight.w700,
                      ),
                      side: BorderSide(
                        color: startTab == LocalLibrary.startTabPlayer
                            ? Colors.amber
                            : Colors.white12,
                      ),
                      onSelected: (_) =>
                          _setDefaultStartTab(LocalLibrary.startTabPlayer),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(color: Colors.white12, height: 1),
              const SizedBox(height: 6),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: Colors.amber,
                title: const Text(
                  'Include Shorts (≤ 60s)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  'Turn off to hide short-form videos from Discover & Feed. Direct /shorts/ links still play.',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                value: widget.library.includeShorts,
                onChanged: _setIncludeShorts,
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: Colors.amber,
                title: const Text(
                  'Hide Watched in Feed',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  'Hide videos in your History from Feed. A video joins History after you play half of it (30s for live). One you left after more than a minute is hidden too, and marked "not finished".',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                value: widget.library.hideWatchedInFeed,
                onChanged: _setHideWatchedInFeed,
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: Colors.amber,
                title: const Text(
                  'Auto-Load Closed Captions (CC)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  'Pre-load captions in your device language when available (YouTube, Internet Archive, PeerTube & direct streams).',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                value: widget.library.autoCaptionsEnabled,
                onChanged: _setAutoCaptions,
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: Colors.amber,
                title: const Text(
                  'Auto-Seed Buzz Topics (Cold Start)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  'Use public RSS news keywords to seed an empty Feed; turn off for local preset topics.',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                value: widget.library.buzzSeedEnabled,
                onChanged: _setBuzzSeedEnabled,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. Provider On/Off Switches
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Providers',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Enable or disable supported video providers.',
                style: TextStyle(color: Colors.white60, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              _buildProviderSwitchTile(
                providerKey: 'youtube',
                title: 'YouTube',
              ),
              _buildProviderSwitchTile(
                providerKey: 'peertube',
                title: 'PeerTube',
              ),
              _buildProviderSwitchTile(
                providerKey: 'odysee',
                title: 'Odysee',
                subtitle: odyseeWarning,
              ),
              _buildProviderSwitchTile(
                providerKey: 'archive',
                title: 'Archive',
              ),
              _buildProviderSwitchTile(
                providerKey: 'twitch',
                title: 'Twitch (Links)',
                subtitle:
                    'Paste/share links & show starred Twitch channels in Feed',
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        _buildSourceHealthCard(),
        const SizedBox(height: 14),

        // 3. Taste & Blocked Channels
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Taste & Blocked Channels',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Manage topics boosted with "👍 More My Kind", topics downranked with "👎 Don\'t Like", and blocked channels.',
                style: TextStyle(color: Colors.white60, fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              const Text(
                'Boosted Topics',
                style: TextStyle(
                  color: Colors.amber,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              if (boostedTopics.isEmpty)
                const Text(
                  'No boosted topics yet. Tap "👍 More My Kind" on any Feed card.',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: boostedTopics.map((topic) {
                    return InputChip(
                      label: Text(topic),
                      labelStyle: const TextStyle(
                        color: Colors.amber,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      backgroundColor: Colors.amber.withValues(alpha: 0.14),
                      side: BorderSide(
                        color: Colors.amber.withValues(alpha: 0.6),
                      ),
                      deleteIcon: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.amber,
                      ),
                      onDeleted: () => _removeBoostedTopic(topic),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 14),
              const Text(
                'Disliked Topics',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              if (dislikedTopics.isEmpty)
                const Text(
                  'No disliked topics yet. Tap "👎 Don\'t Like" on any Feed card.',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: dislikedTopics.map((topic) {
                    return InputChip(
                      label: Text(topic),
                      labelStyle: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                      backgroundColor: Colors.redAccent.withValues(alpha: 0.14),
                      side: BorderSide(
                        color: Colors.redAccent.withValues(alpha: 0.45),
                      ),
                      deleteIcon: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.white70,
                      ),
                      onDeleted: () => _removeDislikedTopic(topic),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 16),
              const Divider(color: Colors.white12),
              const SizedBox(height: 10),
              const Text(
                'Blocked Channels',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              if (blockedChannels.isEmpty)
                const Text(
                  'No blocked channels.',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                )
              else
                ...blockedChannels.map((channel) {
                  return Card(
                    color: const Color(0xFF242424),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.block_rounded,
                        color: Colors.redAccent,
                        size: 20,
                      ),
                      title: Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        [
                          channel.platform.name.toUpperCase(),
                          if (channel.instanceHost != null &&
                              channel.instanceHost!.isNotEmpty)
                            channel.instanceHost!,
                        ].join(' • '),
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11.5,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () => _unblockChannel(channel),
                        child: const Text(
                          'Unblock',
                          style: TextStyle(
                            color: Colors.amber,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (kIsWeb)
          const Padding(
            padding: EdgeInsets.only(bottom: 14),
            child: Text(
              'Your history and preferences are saved in this browser only. Refreshing keeps them. Clearing the browser\'s data erases them, so export a backup from time to time.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.amber, fontSize: 12.5),
            ),
          ),
        const Center(
          child: Text(
            kIsWeb
                ? 'Usher Web v0.25 (from app v1.0.4.16) • Apache 2.0'
                : 'Usher Free v1.0.4.18 (CC 0.0.3) • Apache 2.0',
            style: TextStyle(
              color: Colors.white38,
              fontSize: 11.5,
              letterSpacing: 0.3,
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  void _openPeerTubeServers() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServerLoginScreen(
          peerTubeProvider: widget.peerTubeProvider,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Text('Local Library'),
        flexibleSpace: const WebEditionLabel(),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          // Closer together, so the title keeps its place on a phone.
          IconButtonTheme(
            data: IconButtonThemeData(
              style: IconButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.dns_outlined),
                  tooltip: 'PeerTube Servers',
                  onPressed: _openPeerTubeServers,
                ),
                IconButton(
                  icon: const Icon(Icons.upload_file),
                  tooltip: 'Export JSON Backup',
                  onPressed: _exportBackupToClipboard,
                ),
                IconButton(
                  icon: const Icon(Icons.download),
                  tooltip: 'Import JSON Backup',
                  onPressed: _showImportDialog,
                ),
                if (_tabController.index == 1 &&
                    widget.library.historyWithNotFinished.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.delete_sweep),
                    tooltip: 'Clear Watch History',
                    onPressed: _clearHistory,
                  ),
                const InfoButton(),
              ],
            ),
          ),
          const WebFullTabCloseButton(),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.amber,
          labelColor: Colors.amber,
          unselectedLabelColor: Colors.white60,
          onTap: (_) => setState(() {}),
          tabs: const [
            Tab(text: 'Bookmarks'),
            Tab(text: 'History'),
            Tab(text: 'Preferences'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildVideoList(widget.library.bookmarks, isHistoryTab: false),
                _buildVideoList(
                  widget.library.historyWithNotFinished,
                  isHistoryTab: true,
                ),
                _buildPreferencesTab(),
              ],
            ),
    );
  }
}
