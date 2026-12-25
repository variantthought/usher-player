import 'package:flutter/material.dart';

enum DontLikeChoice {
  lessLikeThis,
  blockChannel,
}

/// Presents a compact 2-choice bottom sheet for the "👎 Don't Like" action:
/// - [DontLikeChoice.lessLikeThis]: hides the video & shows its word family less often
/// - [DontLikeChoice.blockChannel]: blocks the creator/channel in LocalLibrary
/// - `null`: cancelled (harmless)
Future<DontLikeChoice?> showDontLikeChoiceSheet(
  BuildContext context, {
  String? channelName,
}) {
  final cleanChannel = channelName?.trim() ?? '';
  final blockSubtitle = cleanChannel.isNotEmpty
      ? 'Hide all videos from "$cleanChannel" (undo in Library > Preferences)'
      : 'Hide all videos from this channel (undo in Library > Preferences)';

  return showModalBottomSheet<DontLikeChoice>(
    context: context,
    backgroundColor: const Color(0xFF1A1A1A),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const Text(
                "👎 Don't Like",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: const Color(0xFF242424),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(
                    Icons.thumb_down_off_alt_rounded,
                    color: Colors.amber,
                  ),
                  title: const Text(
                    'Less Like This',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Hide this video and suggest fewer like it',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(
                    DontLikeChoice.lessLikeThis,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Material(
                color: const Color(0xFF242424),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(
                    Icons.block_rounded,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Block Channel',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    blockSubtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(
                    DontLikeChoice.blockChannel,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(sheetContext).pop(null),
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
