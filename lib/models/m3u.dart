import 'dart:convert';

import 'track.dart';

/// One line of an M3U playlist.
typedef M3uEntry = ({String path, String? artist, String? title});

/// Writes an extended M3U playlist, which most players can read.
String encodeM3u(String name, List<Track> tracks) {
  String oneLine(String text) => text.replaceAll(RegExp(r'[\r\n]+'), ' ');
  return [
    '#EXTM3U',
    '#PLAYLIST:${oneLine(name)}',
    for (final track in tracks) ...[
      '#EXTINF:${track.duration.inSeconds},'
          '${oneLine(track.artist)} - ${oneLine(track.title)}',
      track.path,
    ],
    '',
  ].join('\n');
}

/// Reads plain or extended M3U. Web addresses are skipped.
({String? name, List<M3uEntry> entries}) decodeM3u(List<int> bytes) {
  String? name;
  String? artist;
  String? title;
  final entries = <M3uEntry>[];

  for (final raw in const LineSplitter().convert(_decodeText(bytes))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#PLAYLIST:')) {
      name = line.substring('#PLAYLIST:'.length).trim();
    } else if (line.startsWith('#EXTINF:')) {
      final label = line.substring(line.indexOf(',') + 1);
      final dash = label.indexOf(' - ');
      if (line.contains(',') && dash > 0) {
        artist = label.substring(0, dash).trim();
        title = label.substring(dash + 3).trim();
      }
    } else if (!line.startsWith('#')) {
      final path = _toPath(line);
      if (path != null) {
        entries.add((path: path, artist: artist, title: title));
      }
      artist = title = null;
    }
  }
  return (name: name == null || name.isEmpty ? null : name, entries: entries);
}

/// UTF-8 when valid; older Windows players wrote Latin-1.
String _decodeText(List<int> bytes) {
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = latin1.decode(bytes);
  }
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}

String? _toPath(String line) {
  if (line.startsWith('file://')) {
    try {
      return Uri.parse(line).toFilePath(windows: false);
    } on Object {
      return null;
    }
  }
  if (line.contains('://')) return null;
  return line.replaceAll(r'\', '/');
}
