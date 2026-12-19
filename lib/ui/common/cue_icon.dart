import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Line icons from prototype/index.html (<symbol> set): 1.6 stroke, round caps.
const _paths = <String, String>{
  'microphone': '<rect x="7" y="2" width="10" height="13" rx="5" fill="#B8EE70"/><path d="M7 6.5h2.8M14.2 6.5H17M7 9.5h2.8M14.2 9.5H17M4 10.5a8 8 0 0 0 16 0M12 18.5V22M8.5 22h7"/>',
  'microphoneOff': '<rect x="7" y="2" width="10" height="13" rx="5" fill="#FFFFFF"/><path d="M7 6.5h2.8M14.2 6.5H17M7 9.5h2.8M14.2 9.5H17M4 10.5a8 8 0 0 0 16 0M12 18.5V22M8.5 22h7"/>',
  'microphoneOn': '<rect x="7" y="2" width="10" height="13" rx="5" fill="#B8EE70"/><path d="M7 6.5h2.8M14.2 6.5H17M7 9.5h2.8M14.2 9.5H17M4 10.5a8 8 0 0 0 16 0M12 18.5V22M8.5 22h7"/>',
  'plus': '<path d="M12 5v14M5 12h14"/>',
  'arrow': '<path d="m9 5 7 7-7 7"/>',
  'back': '<path d="m15 5-7 7 7 7"/>',
  'up': '<path d="m6 15 6-6 6 6"/>',
  'down': '<path d="m6 9 6 6 6-6"/>',
  'close': '<path d="m6 6 12 12M18 6 6 18"/>',
  'more': '<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>',
  'search': '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 4 4"/>',
  'book': '<path d="M12 5C8 2 4 3 3 4v15c3-2 6-2 9 0 3-2 6-2 9 0V4c-3-2-6-2-9 1Zm0 0v14"/>',
  'note': '<path d="M14 3H5v18h14V8Zm0 0v5h5M8 12h8M8 16h5"/>',
  'comment': '<path d="M20 4H4v13h4v4l5-4h7ZM8 8h8M8 12h5"/>',
  'highlight': '<path d="m14 4 6 6-8 8H8v-4ZM8 14l-4 4v2h6M4 22h16"/>',
  'restart': '<path d="M6 5v14M19 5 9 12l10 7Z"/>',
  'camera': '<rect x="3" y="6" width="13" height="13" rx="2"/><path d="m16 10 5-3v11l-5-3"/>',
  'home': '<path d="m3 10 9-7 9 7v11h-6v-7H9v7H3Z"/>',
  'play': '<path d="m6 3 15 9-15 9Z"/>',
  'pause': '<path d="M7 4h3v16H7zM14 4h3v16h-3z"/>',
  'rehearsalPlay': '<path d="M8 4.7a1.25 1.25 0 0 0-1.9 1.1v12.4a1.25 1.25 0 0 0 1.9 1.1l10-6.2a1.3 1.3 0 0 0 0-2.2Z" fill="#B8EE70" stroke="#20221f" stroke-width="1.6" stroke-linejoin="round"/>',
  'rehearsalPause': '<rect x="5.8" y="4.4" width="4.5" height="15.2" rx="1.6" fill="#B8EE70" stroke="#20221f" stroke-width="1.6"/><rect x="13.7" y="4.4" width="4.5" height="15.2" rx="1.6" fill="#B8EE70" stroke="#20221f" stroke-width="1.6"/>',
  'cameraSwitch': '<path d="M6.63 6.63A7.6 7.6 0 0 1 19.6 12M17.37 17.37A7.6 7.6 0 0 1 4.4 12" stroke-width="2.1"/>'
      '<path d="M17.75 12.1h3.7l-1.85 3.2ZM6.25 11.9h-3.7l1.85-3.2Z" fill="currentColor" stroke-width="1.2"/>',
  'star': '<path d="m12 3 2.8 5.6 6.2.9-4.5 4.4 1.1 6.2-5.6-3-5.6 3 1.1-6.2L3 9.5l6.2-.9Z"/>',
  'share': '<circle cx="18" cy="5" r="2.5"/><circle cx="6" cy="12" r="2.5"/><circle cx="18" cy="19" r="2.5"/><path d="m8.2 10.8 7.6-4.4M8.2 13.2l7.6 4.4"/>',
  'file': '<path d="M14 3H6v18h12V7Zm0 0v4h4"/>',
  'edit': '<path d="M4 20h4L19 9l-4-4L4 16Zm9-13 4 4"/>',
  'underline': '<path d="M6 4v7a6 6 0 0 0 12 0V4M4 21h16"/>',
  'eraser': '<path d="m3 14 11-11 7 7-10 10H9zM8 9l7 7M10 20h11"/>',
  'trash': '<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>',
  'sound': '<path d="M4 9v6h4l5 4V5L8 9ZM16 9a4 4 0 0 1 0 6"/>',
  'gallery': '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="10" r="2"/><path d="m21 16-5-5-9 9"/>',
  'sparkle': '<path d="M10 6Q11 13 18 14Q11 15 10 22Q9 15 2 14Q9 13 10 6Z"/><path d="M18 2Q18.5 5.5 22 6Q18.5 6.5 18 10Q17.5 6.5 14 6Q17.5 5.5 18 2Z"/>',
  'switch': '<path d="M4 7h13l-3-3M20 17H7l3 3"/>',
  'timer': '<circle cx="12" cy="13.5" r="7.5"/><path d="M12 9.5v4l2.5 2M9.5 2.5h5"/>',
  'calendar': '<rect x="3.5" y="5" width="17" height="15" rx="3"/><path d="M3.5 10h17M8 3v4M16 3v4"/>',
  'receive': '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  'send': '<path d="M12 15V4M7 9l5-5 5 5M5 20h14"/>',
  'check': '<path d="m5 12.5 4.2 4L19 7"/>',
  'settings': '<path d="M9.96 5.41 10.44 2.93 13.56 2.93 14.04 5.41 15.22 5.90 17.31 4.49 19.51 6.69 18.10 8.78 18.59 9.96 21.07 10.44 21.07 13.56 18.59 14.04 18.10 15.22 19.51 17.31 17.31 19.51 15.22 18.10 14.04 18.59 13.56 21.07 10.44 21.07 9.96 18.59 8.78 18.10 6.69 19.51 4.49 17.31 5.90 15.22 5.41 14.04 2.93 13.56 2.93 10.44 5.41 9.96 5.90 8.78 4.49 6.69 6.69 4.49 8.78 5.90Z"/><circle cx="12" cy="12" r="2.8"/>',
};

/// Icons that are always drawn as solid shapes.
const _solid = {'sparkle'};

class CueIcon extends StatelessWidget {
  const CueIcon(
    this.name, {
    super.key,
    this.size = 22,
    this.color,
    this.filled = false,
    this.strokeWidth = 1.6,
  });
  final String name;
  final double size;
  final Color? color;

  /// Solid shape (play, pause, filled star) instead of an outline.
  final bool filled;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final c =
        color ??
        IconTheme.of(context).color ??
        DefaultTextStyle.of(context).style.color ??
        Colors.black;
    // Keep pale marker colors visible against paper, including the nib.
    final paint = name == 'highlight' && filled
        ? 'fill="currentColor" stroke="#20221f" stroke-width="$strokeWidth" stroke-linecap="round" stroke-linejoin="round"'
        : filled || _solid.contains(name)
        ? 'fill="currentColor" stroke="none"'
        : 'fill="none" stroke="currentColor" stroke-width="$strokeWidth" stroke-linecap="round" stroke-linejoin="round"';
    final svg =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g $paint>${_paths[name]}</g></svg>';
    return SizedBox(
      width: size,
      height: size,
      child: SvgPicture.string(
        svg,
        width: size,
        height: size,
        theme: SvgTheme(currentColor: c),
      ),
    );
  }
}
