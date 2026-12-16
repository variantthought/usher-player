import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VisionProScreen extends StatelessWidget {
  const VisionProScreen({super.key});

  static const String _repoUrl = 'https://github.com/variantthought/usher-player';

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
        title: const Text('Usher Pro & Vision'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildPhilosophyCard(),
          const SizedBox(height: 20),
          _buildSectionHeader(
            title: 'Usher Pro Pillars',
            badge: 'com.usherplayer.pro',
          ),
          const SizedBox(height: 8),
          const Text(
            'Upcoming companion edition engineered for personal, self-hosted cinema libraries—with the same strict privacy guarantees.',
            style: TextStyle(color: Colors.white60, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 12),
          const _PillarCard(
            icon: Icons.dns_rounded,
            title: 'Private Media Server Connectors',
            description:
                'Connect directly to Jellyfin, Emby, Plex, Immich, and NAS/WebDAV servers with on-device encrypted credentials.',
          ),
          const SizedBox(height: 10),
          const _PillarCard(
            icon: Icons.movie_filter_rounded,
            title: '2:3 Cinema Poster Shelf',
            description:
                'Browse your personal film and series library in a classic 2:3 cinema poster shelf with instant trailer previews.',
          ),
          const SizedBox(height: 10),
          const _PillarCard(
            icon: Icons.push_pin_rounded,
            title: 'Pin Web Classics Alongside Private Collections',
            description:
                'Curate unified shelves by pinning public web classics alongside your private self-hosted media collections.',
          ),
          const SizedBox(height: 10),
          const _PillarCard(
            icon: Icons.search_rounded,
            title: 'Cross-Library Theater Search',
            description:
                'Search once across your local bookmarks, web sources, and connected home media servers from a single theater view.',
          ),
          const SizedBox(height: 20),
          _buildPricingCard(),
          const SizedBox(height: 20),
          _buildGitHubCard(context),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildPhilosophyCard() {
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
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.verified_user_outlined,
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
                      'Usher Free v1.0.0',
                      style: TextStyle(
                        color: Colors.amber,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Privacy-First Open Source Cinema',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Usher Free is 100% free and open-source (Apache 2.0) forever. Everything stays on your device—with zero ads, zero tracking, and zero cloud accounts.',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _PhilosophyBadge(
                icon: Icons.code,
                label: 'Apache 2.0 Forever',
              ),
              _PhilosophyBadge(
                icon: Icons.block,
                label: 'Zero Ads',
              ),
              _PhilosophyBadge(
                icon: Icons.visibility_off_outlined,
                label: 'Zero Tracking',
              ),
              _PhilosophyBadge(
                icon: Icons.cloud_off_outlined,
                label: 'Zero Cloud Accounts',
              ),
            ],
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

  Widget _buildPricingCard() {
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
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 10),
          Text(
            'Usher Free stays 100% free and open-source (Apache 2.0) forever. When Usher Pro launches as a separate companion edition (com.usherplayer.pro), it will be offered at a symbolic \$1 one-time price—no subscriptions, no ads, and no cloud accounts—to support ongoing cross-platform development.',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGitHubCard(BuildContext context) {
    return Card(
      color: const Color(0xFF1E1E1E),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Colors.white12),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _copyRepoUrl(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white12),
                ),
                child: const Icon(
                  Icons.source_outlined,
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
                      'Open-Source Repository (Apache 2.0)',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      _repoUrl,
                      style: TextStyle(
                        color: Colors.amber,
                        fontSize: 12.5,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Tap to copy repository link',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, color: Colors.white70),
                tooltip: 'Copy GitHub URL',
                onPressed: () => _copyRepoUrl(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhilosophyBadge extends StatelessWidget {
  final IconData icon;
  final String label;

  const _PhilosophyBadge({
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

class _PillarCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  const _PillarCard({
    required this.icon,
    required this.title,
    required this.description,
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}
