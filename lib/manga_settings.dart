import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'theme.dart';

// Strip ('0') or paged ('1'). Right-to-left and side taps default to on.
const mangaModeKey = 'manga_mode',
    mangaRtlKey = 'manga_rtl',
    mangaTapsKey = 'manga_taps',
    mangaSpreadsKey = 'manga_spreads',
    mangaCropKey = 'manga_crop_margins',
    mangaContrastKey = 'manga_contrast',
    mangaSaturationKey = 'manga_saturation',
    mangaSharpnessKey = 'manga_sharpness';

const mangaImageDefaults = {
  mangaCropKey: '0',
  mangaContrastKey: '1',
  mangaSaturationKey: '1',
  mangaSharpnessKey: '0',
};

const mangaReaderKeys = [
  mangaModeKey,
  mangaRtlKey,
  mangaTapsKey,
  mangaSpreadsKey,
  mangaCropKey,
  mangaContrastKey,
  mangaSaturationKey,
  mangaSharpnessKey,
];

double _value(String? text, double fallback, double min, double max) {
  final value = double.tryParse(text ?? '');
  return value != null && value.isFinite ? value.clamp(min, max) : fallback;
}

class MangaImageSettings {
  final bool crop;
  final double contrast, saturation, sharpness;

  const MangaImageSettings({
    this.crop = false,
    this.contrast = 1,
    this.saturation = 1,
    this.sharpness = 0,
  });

  factory MangaImageSettings.fromPrefs(Map<String, String> prefs) =>
      MangaImageSettings(
        crop: prefs[mangaCropKey] == '1',
        contrast: _value(prefs[mangaContrastKey], 1, .5, 1.5),
        saturation: _value(prefs[mangaSaturationKey], 1, 0, 2),
        sharpness: _value(prefs[mangaSharpnessKey], 0, 0, 1),
      );

  List<double> get colorMatrix {
    final rest = 1 - saturation;
    final r = .2126 * rest * contrast;
    final g = .7152 * rest * contrast;
    final b = .0722 * rest * contrast;
    final gain = saturation * contrast;
    final offset = 127.5 * (1 - contrast);
    return [
      r + gain,
      g,
      b,
      0,
      offset,
      r,
      g + gain,
      b,
      0,
      offset,
      r,
      g,
      b + gain,
      0,
      offset,
      0,
      0,
      0,
      1,
      0,
    ];
  }

  bool get hasColorAdjustment => contrast != 1 || saturation != 1;
}

/// Shared by Profile settings and the controls available while reading.
class MangaImageControls extends StatelessWidget {
  final MangaImageSettings settings;
  final void Function(String key, String value, bool persist) onChanged;

  const MangaImageControls({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  Widget _slider(
    String key,
    String label,
    double value,
    double min,
    double max,
  ) {
    final percent = '${(value * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(label)),
              Text(percent, style: TextStyle(color: shokoDim)),
            ],
          ),
          Semantics(
            label: label,
            child: Slider(
              min: min,
              max: max,
              divisions: ((max - min) * 20).round(),
              label: percent,
              value: value,
              onChanged: (v) => onChanged(key, v.toStringAsFixed(2), false),
              onChangeEnd: (v) => onChanged(key, v.toStringAsFixed(2), true),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => GroupCard(
    children: [
      SettingRow(
        Symbols.crop_rounded,
        t('Trim white margins'),
        toggle: settings.crop,
        onToggle: (value) => onChanged(mangaCropKey, value ? '1' : '0', true),
      ),
      _slider(mangaContrastKey, t('Contrast'), settings.contrast, .5, 1.5),
      _slider(mangaSaturationKey, t('Saturation'), settings.saturation, 0, 2),
      _slider(mangaSharpnessKey, t('Sharpness'), settings.sharpness, 0, 1),
      if (settings.crop ||
          settings.sharpness != 0 ||
          settings.hasColorAdjustment)
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.only(right: 12, bottom: 6),
            child: TextButton(
              onPressed: () => mangaImageDefaults.forEach(
                (key, value) => onChanged(key, value, true),
              ),
              child: Text(t('Reset image adjustments')),
            ),
          ),
        ),
    ],
  );
}
