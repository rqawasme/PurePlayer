import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../models/sound_settings.dart';
import '../providers/sound_provider.dart';

/// Equalizer, playback speed and silence skipping.
class SoundScreen extends ConsumerWidget {
  const SoundScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sound = ref.watch(soundProvider);
    final notifier = ref.read(soundProvider.notifier);
    final equalizer = ref.watch(equalizerProvider).value;

    return Scaffold(
      appBar: AppBar(title: const Text('Sound')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ListTile(
            title: const Text('Speed'),
            trailing: Text('${sound.speed.toStringAsFixed(2)}×'),
          ),
          _SettledSlider(
            value: sound.speed,
            min: SoundSettings.minSpeed,
            max: SoundSettings.maxSpeed,
            // Steps of 0.05, which puts normal speed on a stop.
            divisions: 30,
            label: (value) => '${value.toStringAsFixed(2)}×',
            onChanged: (value) => notifier.update(
              sound.copyWith(speed: (value * 20).round() / 20),
            ),
          ),
          SwitchListTile(
            title: const Text('Skip silence'),
            subtitle: const Text('Jumps over quiet gaps in a track'),
            value: sound.skipSilence,
            onChanged: (value) =>
                notifier.update(sound.copyWith(skipSilence: value)),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Equalizer'),
            value: sound.equalizerOn,
            onChanged: (value) =>
                notifier.update(sound.copyWith(equalizerOn: value)),
          ),
          if (equalizer == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Play something first: your phone only shows its equalizer '
                'bands once music has been loaded.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final preset in EqualizerPreset.values)
                    ActionChip(
                      label: Text(preset.label),
                      onPressed: () => notifier.update(
                        sound.copyWith(
                          equalizerOn: true,
                          gains: [
                            for (final band in equalizer.bands)
                              preset.gainAt(band.centerFrequency),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            for (final band in equalizer.bands)
              _BandSlider(
                band: band,
                parameters: equalizer,
                enabled: sound.equalizerOn,
                gain: sound.gainOf(band.index),
                onChanged: (gain) => notifier.update(
                  sound.copyWith(
                    gains: [
                      for (final other in equalizer.bands)
                        other.index == band.index
                            ? gain
                            : sound.gainOf(other.index),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _BandSlider extends StatelessWidget {
  const _BandSlider({
    required this.band,
    required this.parameters,
    required this.enabled,
    required this.gain,
    required this.onChanged,
  });

  final AndroidEqualizerBand band;
  final AndroidEqualizerParameters parameters;
  final bool enabled;
  final double gain;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final hertz = band.centerFrequency;
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            hertz < 1000
                ? '${hertz.round()} Hz'
                : '${(hertz / 1000).toStringAsFixed(1)} kHz',
            textAlign: TextAlign.end,
          ),
        ),
        Expanded(
          child: _SettledSlider(
            value: gain,
            min: parameters.minDecibels,
            max: parameters.maxDecibels,
            label: (value) => '${value.toStringAsFixed(1)} dB',
            onChanged: enabled ? onChanged : null,
          ),
        ),
      ],
    );
  }
}

/// A slider that reports where it was let go rather than every step there, each
/// of which would be a database write.
class _SettledSlider extends StatefulWidget {
  const _SettledSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.label,
    required this.onChanged,
    this.divisions,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double value) label;
  final ValueChanged<double>? onChanged;

  @override
  State<_SettledSlider> createState() => _SettledSliderState();
}

class _SettledSliderState extends State<_SettledSlider> {
  double? _dragged;

  @override
  Widget build(BuildContext context) {
    final value = (_dragged ?? widget.value).clamp(widget.min, widget.max);
    return Slider(
      value: value,
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      label: widget.label(value),
      semanticFormatterCallback: widget.label,
      onChanged: widget.onChanged == null
          ? null
          : (value) => setState(() => _dragged = value),
      onChangeEnd: (value) {
        setState(() => _dragged = null);
        widget.onChanged?.call(value);
      },
    );
  }
}
