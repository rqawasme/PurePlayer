import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// A named equalizer curve.
///
/// Phones differ in how many bands they offer and where, so a preset is a set
/// of points to interpolate between rather than one gain per band.
enum EqualizerPreset {
  flat('Flat', {1000: 0}),
  bass('Bass boost', {60: 6, 230: 4, 910: 0, 14000: 0}),
  treble('Treble boost', {60: 0, 910: 0, 3600: 4, 14000: 6}),
  vocal('Vocal', {60: -2, 230: 0, 910: 4, 3600: 3, 14000: -1}),
  rock('Rock', {60: 5, 230: 2, 910: -1, 3600: 2, 14000: 5}),
  spoken('Spoken word', {60: -6, 230: -1, 910: 3, 3600: 4, 14000: 0});

  const EqualizerPreset(this.label, this._curve);

  final String label;

  /// Hertz to decibels, ascending.
  final Map<int, double> _curve;

  /// The gain at [hertz], interpolated on a logarithmic frequency scale.
  double gainAt(double hertz) {
    final points = _curve.entries.toList();
    if (hertz <= points.first.key) return points.first.value;
    for (var i = 1; i < points.length; i++) {
      final (low, high) = (points[i - 1], points[i]);
      if (hertz <= high.key) {
        final t = log(hertz / low.key) / log(high.key / low.key);
        return low.value + (high.value - low.value) * t;
      }
    }
    return points.last.value;
  }
}

/// Equalizer, speed and silence skipping.
@immutable
class SoundSettings {
  const SoundSettings({
    this.equalizerOn = false,
    this.gains = const [],
    this.speed = 1,
    this.skipSilence = false,
  });

  static const minSpeed = 0.5;
  static const maxSpeed = 2.0;

  final bool equalizerOn;

  /// Decibels for each of the phone's bands. Bands beyond the end are flat.
  final List<double> gains;
  final double speed;
  final bool skipSilence;

  double gainOf(int band) => band < gains.length ? gains[band] : 0;

  SoundSettings copyWith({
    bool? equalizerOn,
    List<double>? gains,
    double? speed,
    bool? skipSilence,
  }) => SoundSettings(
    equalizerOn: equalizerOn ?? this.equalizerOn,
    gains: gains ?? this.gains,
    speed: speed ?? this.speed,
    skipSilence: skipSilence ?? this.skipSilence,
  );

  String encode() => jsonEncode({
    'equalizerOn': equalizerOn,
    'gains': gains,
    'speed': speed,
    'skipSilence': skipSilence,
  });

  factory SoundSettings.decode(String? raw) {
    if (raw == null) return const SoundSettings();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return SoundSettings(
        equalizerOn: json['equalizerOn'] == true,
        gains: [
          for (final gain in json['gains'] as List? ?? const [])
            (gain as num).toDouble(),
        ],
        speed: ((json['speed'] as num?)?.toDouble() ?? 1).clamp(
          minSpeed,
          maxSpeed,
        ),
        skipSilence: json['skipSilence'] == true,
      );
    } on Object {
      return const SoundSettings();
    }
  }
}
