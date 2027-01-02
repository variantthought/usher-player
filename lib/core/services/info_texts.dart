/// The pages behind the "i" button. The same texts serve the phone app and
/// Usher Web, so a change here reaches both.
enum InfoPage {
  help('help', 'Help'),
  proCon('pro-con', 'Pro and Con'),
  download('download', 'Get the Android app');

  const InfoPage(this.path, this.title);

  /// Last part of the page's address in Usher Web, such as `/app/help/`.
  final String path;
  final String title;

  static const String apkUrl =
      'https://github.com/variantthought/usher-player/releases/latest/download/usher.apk';

  static List<InfoPage> menu({required bool onWeb}) =>
      onWeb ? values : const [help, proCon];

  static InfoPage? fromAddress(Uri address) {
    final parts = address.pathSegments.where((part) => part.isNotEmpty);
    if (parts.isEmpty) return null;
    for (final page in values) {
      if (parts.last == page.path) return page;
    }
    return null;
  }

  String get intro => switch (this) {
        help => 'Usher, a calm player for videos from several places.',
        proCon => 'What Usher does well, and what it does not do.',
        download => 'Usher for Android phones and tablets. Free.',
      };

  List<InfoSection> get sections => switch (this) {
        help => _help,
        proCon => _proCon,
        download => _download,
      };
}

/// Words between `**` are shown in bold. A paragraph starting with `- ` is a
/// bullet.
class InfoSection {
  final String title;
  final List<String> lines;
  final List<String> pros;
  final List<String> cons;
  final String prosTitle;
  final String consTitle;
  final List<String> after;

  const InfoSection(
    this.title,
    this.lines, {
    this.pros = const [],
    this.cons = const [],
    this.prosTitle = 'Pros',
    this.consTitle = 'Cons',
    this.after = const [],
  });
}

const List<InfoSection> _help = [
  InfoSection('What Usher is', [
    '**Watch in peace.** Videos usually play through without being cut by ads. Usher adds no ads of its own.',
    '**You run your Feed.** You decide what comes up, through what you watch and what you tap.',
    'Usher brings YouTube, PeerTube, Odysee, Internet Archive and Twitch links together in one place. There is no account to create. Your history and your tastes stay on your own device. Usher is free and open source.',
  ]),
  InfoSection('The four tabs', [
    '- **Player:** plays the video. You can also paste a link here.',
    '- **Feed:** suggests videos, and lets you search.',
    '- **Premier:** shows what is planned for Usher Pro.',
    '- **Library:** holds your bookmarks, your history and your preferences.',
  ]),
  InfoSection('Watching a video', [
    '- Tap any video in the Feed, or paste a link in the Player and tap **Load**, then **Play**.',
    '- On an Android phone, you can also share a link from another app and choose Usher.',
    'The buttons under the video:',
    '- **CC:** captions on or off. Amber means on.',
    '- **Fit or Fill:** shows the whole picture, or zooms in to fill the space.',
    '- **Expand:** makes the player larger.',
    '- **Star:** makes the channel a favorite, so its new videos come up in your Feed.',
    '- **Bookmark:** saves the video in your Library.',
    '- **Share:** gives a link that opens this exact video in Usher Web.',
    '- **Picture-in-Picture:** at the top of the screen, on phones that support it. It keeps the video in a small window while you use other apps.',
  ]),
  InfoSection('Making the Feed yours', [
    'The Feed learns from what you watch and from what you tell it.',
    '- **More My Kind:** brings more videos on that subject.',
    '- **Don’t Like, then Less Like This:** hides the video and shows that kind less often, a little less each time you tap it. Your favorite channels are not affected.',
    '- **Don’t Like, then Block Channel:** hides everything from that channel.',
    'You can undo any of these in **Library > Preferences**.',
    '- **Not Today:** takes the video out of the Feed until tomorrow. It then comes back once. Your tastes do not change.',
    '- **Passing by:** a video you stop on and do not pick leaves the Feed after a day, or 2 days for a favorite channel, and does not come back.',
  ]),
  InfoSection('Videos you have already watched', [
    'Once you have played half of a video, or 30 seconds of a live video, it joins your history and leaves the Feed, so new ones can take its place. Skipping ahead does not count. Usher remembers your last 200 watched videos.',
    'To see watched videos in the Feed again, turn off **Hide Watched in Feed** in Library > Preferences.',
  ]),
  InfoSection('Searching', [
    'Type in the search box at the top of the Feed. Put words between "quotes" to find that exact phrase. The buttons below the box limit the search to one source.',
  ]),
  InfoSection('Captions', [
    'When a video has captions, Usher shows them in your device’s language if it can, or in another language the video offers. If there are none, your phone’s Live Caption may help. Some videos have words printed into the picture itself, and those cannot be turned off.',
  ]),
  InfoSection('Useful preferences', [
    '- Choose whether Usher opens on the Feed or the Player.',
    '- Hide Shorts (60 seconds or less).',
    '- Hide videos you have already watched, or show them again.',
    '- Turn each source on or off.',
  ]),
  InfoSection('Keeping your library safe', [
    'Your library exists only on your device, or only in your browser if you use the web version. Clearing the browser’s data, or uninstalling the app, erases it.',
    '- **To save it:** Library > Export JSON Backup. The backup is copied, so paste it into a note or a file and keep it.',
    '- **To bring it back:** Library > Import JSON Backup, paste it, then tap Merge Backup. This also moves your library between the phone and the web.',
  ]),
  InfoSection('If something does not work', [
    '- **“Content Blocked by Provider”:** the owner does not allow the video to play outside the original site, or it is limited by age or country. Tap **Open in Browser**.',
    '- **“Archive is slow, still loading”:** Internet Archive is sometimes slow. Usher keeps trying, and you can keep waiting.',
    '- **The video is slow to start:** some sources take longer, Odysee above all. Give it a moment.',
    '- **An ad plays on YouTube:** it comes from YouTube. Usher adds no ads of its own and does not block YouTube’s.',
    '- **A source is missing from the Feed:** it may not be answering. Tap the warning line to try again. Library > Preferences > Source Health shows the reason.',
  ]),
  InfoSection('About the “Possible AI content” label', [
    'Tap the label to see why it is there. Sometimes the creator said so on the site. Otherwise it is a guess from the title, the tags or the description. It is not proof, and a video without the label may still be made with AI.',
  ]),
];

const List<InfoSection> _proCon = [
  InfoSection(
    'Usher and YouTube',
    [],
    pros: [
      '**Watch in peace:** videos usually play through without being cut by ads',
      '**You run your Feed:** suggestions come from what you watch and what you tap, not from what YouTube wants to push',
      'YouTube, PeerTube, Odysee, Internet Archive and Twitch links in one place',
      'No account needed',
      'Your history and tastes stay on your device',
      'One switch hides Shorts',
      'A “Possible AI content” label (a guess, not proof)',
      'Old films from the Archive beside today’s videos',
      'Open source, with a backup you can copy and take away',
      'A web version with nothing to install',
    ],
    cons: [
      'A few videos refuse to play outside YouTube',
      'YouTube may still show its ads',
      'YouTube search depends on volunteer sites that can go down',
      'No comments, likes or live chat',
      'No automatic sync between devices',
      'No TV app, casting or downloads',
      'The Android app is installed and updated by hand',
      'Made and supported by one person',
    ],
  ),
  InfoSection(
    'Usher and apps such as Grayjay or NewPipe',
    [
      'These apps take the video out of the site and play it in their own player. Usher shows YouTube, Odysee and Twitch videos in the site’s own player.',
    ],
    pros: [
      'Leaves the creators’ views and ads alone',
      'Respects owners who do not allow their videos elsewhere',
      'Less likely to be blocked by YouTube',
      'A web version that opens from a link',
      'Films from the Internet Archive',
      'Suggests videos by taste, not only from channels you follow',
      'Open source, under the Apache 2.0 license',
    ],
    cons: [
      'No downloads',
      'YouTube does not play in the background or with the screen locked',
      'YouTube may show its ads',
      'Cannot force low quality or sound only on YouTube',
      'No casting',
      'Fewer sources than Grayjay',
      'Younger and much less known, made by one person',
      'Another player also uses the name Usher',
    ],
    after: [
      '**To be fair:** Usher’s YouTube search goes through Piped and Invidious, two volunteer services that do read YouTube’s pages. The videos themselves play in YouTube’s own player.',
    ],
  ),
  InfoSection(
    'Usher Free and Usher Pro',
    ['Usher Pro is planned and is not available yet. This part may change.'],
    prosTitle: 'What Pro is meant to add',
    consTitle: 'Its limits',
    pros: [
      'Your own films and music, from a home server or network drive',
      'A shelf of posters for your films',
      'Playlists with names, mixing several sources',
      'Radio mode, for listening without watching',
      'One payment of \$1, no subscription',
    ],
    cons: [
      'Not finished yet',
      'Most useful if you have your own films, music or server',
      'Not free',
      'On YouTube, radio mode will keep a small player visible, as YouTube’s rules require',
    ],
    after: ['Usher Free stays free and open source.'],
  ),
];

const List<InfoSection> _download = [
  InfoSection('To install it', [
    '- Open this page on your Android phone and tap **Download**.',
    '- Open the downloaded file. The first time, Android asks if your browser may install apps. Allow it.',
    '- Tap **Install**.',
  ]),
  InfoSection('To update it', [
    'Do the same again. The new version installs over the old one and keeps your library. Do not uninstall first, because that erases it.',
  ]),
];
