import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../widgets/playback_restriction_overlay.dart';

class ProVisionScreen extends StatelessWidget {
  const ProVisionScreen({super.key});

  static const String _repoUrl = 'https://github.com/variantthought/usher-player';

  Future<void> _openGitHub(BuildContext context) async {
    await PlaybackRestrictionOverlay.openExternalUrl(
      context,
      _repoUrl,
      fallbackCopiedMessage:
          'GitHub URL copied to clipboard — paste in your browser to open.',
    );
  }

  Future<void> _copyRepoUrl(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: _repoUrl));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('GitHub repository URL copied to clipboard.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.theaters_rounded, color: Colors.amber, size: 22),
            SizedBox(width: 8),
            Text('Premier'),
          ],
        ),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildHeroCard(),
          const SizedBox(height: 20),
          _buildOpenCoreCard(),
          const SizedBox(height: 20),
          _buildSectionHeader(
            title: 'Six Exclusive Capabilities in Usher Pro',
            badge: 'com.usherplayer.pro',
          ),
          const SizedBox(height: 8),
          const Text(
            'Usher Pro installs side-by-side alongside Usher Free and transforms this Premier tab into a live personal theater hub.',
            style: TextStyle(color: Colors.white60, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 12),
          const _CapabilityCard(
            icon: Icons.dns_rounded,
            title: '1. Personal Media Servers',
            description:
                'Stream directly on-device from self-hosted Jellyfin, Emby, Plex, Immich, Navidrome / Subsonic, or local NAS / WebDAV libraries via NativeStreamPlayer.',
          ),
          const SizedBox(height: 10),
          const _CapabilityCard(
            icon: Icons.view_module_rounded,
            title: '2. Unified 2:3 Cinema Poster Shelf',
            description:
                'Browse Continue Watching, Movies, and TV Series in a dedicated 2:3 vertical theater poster grid with season/episode pickers, kept separate from the fast 16:9 daily web Feed.',
          ),
          const SizedBox(height: 10),
          const _CapabilityCard(
            icon: Icons.queue_music_rounded,
            title: '3. Cross-Source Named Playlists & Auto-Advance',
            description:
                'Create, rename, and delete multiple local playlists (stored separately from Watch History) mixing your private server movies, series, or music tracks with YouTube, PeerTube, Odysee, and Internet Archive streams—complete with an "Up Next" queue bar and automatic next-item advance.',
          ),
          const SizedBox(height: 10),
          const _CapabilityCard(
            icon: Icons.radio_rounded,
            title: '4. Radio / Screen-Blackout Mode (📻) & Data Saver',
            description:
                'Listen in a dark room, in your pocket, or on mobile data without burning OLED pixels or battery:',
            bullets: [
              'Pure #000000 OLED Blackout Curtain: Covers the screen in pitch-black with immersive fullscreen and touch-lock so OLED pixels turn off completely while audio keeps playing across playlists.',
              'Effortless Wake & Smart PiP Handoff: Double-tap anywhere on the black screen (or press Android Back) to return to normal video view; minimizing to apps like WhatsApp automatically lifts the curtain into a floating 16:9 Picture-in-Picture mini-window.',
              'Data Saver & Lock-Screen Audio: Switches self-hosted servers (Jellyfin, Navidrome, Immich, NAS) and open streams (PeerTube, Internet Archive) to audio-only / lowest-bitrate tracks with true hardware lock-screen audio, while keeping YouTube embeds policy-safe at low resolution in the foreground.',
            ],
          ),
          const SizedBox(height: 10),
          const _CapabilityCard(
            icon: Icons.push_pin_rounded,
            title: '5. Pin Web Classics to Your Cinema',
            description:
                'Pin full-length public-domain movies, series, or VODs from Internet Archive (archive.org), YouTube, PeerTube, Odysee, and Twitch onto your 2:3 Cinema poster shelf alongside private server titles—using zero local disk space.',
            sourceBadges: [
              _SourceBadge(label: 'ARCHIVE', color: Color(0xFF2E7D32)),
              _SourceBadge(label: 'YT', color: Color(0xFFB71C1C)),
              _SourceBadge(label: 'PEERTUBE', color: Color(0xFFE65100)),
              _SourceBadge(label: 'ODYSEE', color: Color(0xFFC2185B)),
              _SourceBadge(label: 'TWITCH', color: Color(0xFF6441A5)),
              _SourceBadge(label: 'JELLYFIN', color: Color(0xFF5E35B1)),
              _SourceBadge(label: 'NAVIDROME', color: Color(0xFF1565C0)),
              _SourceBadge(label: 'NAS', color: Color(0xFF00695C)),
            ],
          ),
          const SizedBox(height: 10),
          const _CapabilityCard(
            icon: Icons.search_rounded,
            title: '6. Cross-Library Theater Search',
            description:
                'Search your home media servers and public web archives simultaneously in a single unified query.',
          ),
          const SizedBox(height: 20),
          _buildGitHubCard(context),
          const SizedBox(height: 14),
          const Center(
            child: Text(
              'Usher Free v1.0.1 • com.usherplayer',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 11.5,
                letterSpacing: 0.3,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildHeroCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.theaters_rounded,
                  color: Colors.amber,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'USHER PREMIER — THE PRO VISION',
                      style: TextStyle(
                        color: Colors.amber,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'com.usherplayer.pro',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'One calm, private theater room unifying your personal media servers with public-domain cinema—zero ads, zero tracking, zero cloud accounts.',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _PrivacyBadge(icon: Icons.block, label: 'Zero Ads'),
              _PrivacyBadge(
                icon: Icons.visibility_off_outlined,
                label: 'Zero Tracking',
              ),
              _PrivacyBadge(
                icon: Icons.cloud_off_outlined,
                label: 'Zero Subscriptions',
              ),
              _PrivacyBadge(icon: Icons.code, label: 'Apache 2.0 Core'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOpenCoreCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, color: Colors.amber, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'FAIR, SYMBOLIC PRICING — \$1 ONE-TIME UPGRADE',
                  style: TextStyle(
                    color: Colors.amber,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.45,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 10),
          Text(
            'Usher Free stays 100% free and open-source (Apache 2.0) forever—with isolated privacy playback, local watch history, bookmarks, and multi-platform discovery.',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Usher Pro (com.usherplayer.pro) is offered as a separate companion edition at a symbolic \$1 one-time price (~\$0.99 base store tier)—no subscriptions, no ads, and no cloud accounts.',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 13,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required String badge,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
          ),
          child: Text(
            badge,
            style: const TextStyle(
              color: Colors.amber,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGitHubCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.source_outlined, color: Colors.amber, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Open-Source Repository (Apache 2.0)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            _repoUrl,
            style: TextStyle(
              color: Colors.white60,
              fontSize: 12.5,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _openGitHub(context),
                  icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                  label: const Text(
                    'View on GitHub',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () => _copyRepoUrl(context),
                icon: const Icon(
                  Icons.copy_rounded,
                  size: 16,
                  color: Colors.white70,
                ),
                label: const Text(
                  'Copy',
                  style: TextStyle(color: Colors.white70),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Colors.white24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PrivacyBadge extends StatelessWidget {
  final IconData icon;
  final String label;

  const _PrivacyBadge({
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.amber),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _SourceBadge({
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _CapabilityCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final List<String> bullets;
  final List<_SourceBadge> sourceBadges;

  const _CapabilityCard({
    required this.icon,
    required this.title,
    required this.description,
    this.bullets = const [],
    this.sourceBadges = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: Colors.amber, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                if (bullets.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  for (final bullet in bullets)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '• ',
                            style: TextStyle(
                              color: Colors.amber,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              height: 1.4,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              bullet,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 12.5,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (sourceBadges.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: sourceBadges,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
