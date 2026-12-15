// ============================================================================
// TITLE: Usher Phase 3 Step 9 — Local Library, Bookmarks & JSON Backup Screen
// FILE: lib/ui/screens/library_screen.dart
// NOTE: Save this note in NotebookLM as: lib/ui/screens/library_screen.dart
//       Imports:
//         - lib/core/models/video_item.dart (Step 4B)
//         - lib/core/storage/local_library.dart (Step 5B)
// ============================================================================
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';

class LibraryScreen extends StatefulWidget {
  final LocalLibrary library;
  final ValueChanged<VideoItem> onPlayVideo;

  const LibraryScreen({
    super.key,
    required this.library,
    required this.onPlayVideo,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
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
  }

  Future<void> _clearHistory() async {
    await widget.library.clearHistory();
    if (!mounted) return;
    setState(() {});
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

  String _formatDuration(Duration? d) {
    if (d == null) return '';
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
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
                child: item.thumbnailUrl != null &&
                        item.thumbnailUrl!.isNotEmpty
                    ? Image.network(
                        item.thumbnailUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.play_circle_outline,
                          color: Colors.white54,
                        ),
                      )
                    : const Icon(
                        Icons.play_circle_outline,
                        color: Colors.white54,
                      ),
              ),
            ),
            title: Text(
              item.title,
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
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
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
          if (_tabController.index == 1 && widget.library.history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: 'Clear Watch History',
              onPressed: _clearHistory,
            ),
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
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildVideoList(widget.library.bookmarks, isHistoryTab: false),
                _buildVideoList(widget.library.history, isHistoryTab: true),
              ],
            ),
    );
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/ui/screens/library_screen.dart
// DEPENDENCIES: Imports lib/core/models/video_item.dart (Step 4B)
//               Imports lib/core/storage/local_library.dart (Step 5B)
// VERIFY:       flutter analyze lib/ui/screens/library_screen.dart
// NEXT FILE:    Phase 3 Step 10 — lib/ui/screens/subscriptions_feed_screen.dart
//               (Unified PeerTube & Dailymotion Subscriptions + Search Feed UI)
//               Reply "next" or "yes" when ready for me to display Step 10.
// ============================================================================


