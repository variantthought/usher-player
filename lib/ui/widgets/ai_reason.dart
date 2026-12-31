import 'package:flutter/material.dart';

import '../../core/services/ai_content_detector.dart';

/// Tells why a video has the "Possible AI content" label.
Future<void> showAiReason(BuildContext context, String reason) {
  final isGuess = reason != AiContentDetector.declaredReason;
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: const Color(0xFF1A1A1A),
      title: const Text(
        'Possible AI content',
        style: TextStyle(color: Colors.amber, fontSize: 17),
      ),
      content: Text(
        isGuess
            ? '$reason\n\nThis is a guess, not proof. Usher does not look at '
                'the picture or the sound.'
            : reason,
        style: const TextStyle(color: Colors.white70, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK', style: TextStyle(color: Colors.amber)),
        ),
      ],
    ),
  );
}
