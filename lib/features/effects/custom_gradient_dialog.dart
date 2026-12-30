import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/gradients.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/color.dart';

/// Result returned by [showCustomGradientDialog].
class CustomGradientResult {
  const CustomGradientResult({
    required this.name,
    required this.stops,
    this.deleted = false,
  });

  final String name;
  final List<RgbColor> stops;
  final bool deleted;
}

/// Opens a sleek, live-preview custom gradient builder dialog (name, 2–6 color
/// stops, HSV sliders, quick swatches, reverse, shuffle & optional delete).
Future<CustomGradientResult?> showCustomGradientDialog(
  BuildContext context, {
  required String currentGradientId,
  String? initialName,
  List<RgbColor>? initialStops,
  bool isEditing = false,
}) {
  final current = LumisGradients.byId(currentGradientId);
  return showDialog<CustomGradientResult>(
    context: context,
    builder: (_) => _CustomGradientDialog(
      initialName: initialName ?? '',
      initialStops: List<RgbColor>.from(initialStops ?? current.stops),
      isEditing: isEditing,
    ),
  );
}

class _CustomGradientDialog extends StatefulWidget {
  const _CustomGradientDialog({
    required this.initialName,
    required this.initialStops,
    required this.isEditing,
  });

  final String initialName;
  final List<RgbColor> initialStops;
  final bool isEditing;

  @override
  State<_CustomGradientDialog> createState() => _CustomGradientDialogState();
}

class _CustomGradientDialogState extends State<_CustomGradientDialog> {
  static const int _minStops = 2;
  static const int _maxStops = 6;
  static const List<RgbColor> _quickSwatches = [
    RgbColor(255, 0, 128),
    RgbColor(255, 70, 0),
    RgbColor(255, 210, 0),
    RgbColor(80, 255, 80),
    RgbColor(0, 230, 255),
    RgbColor(30, 110, 255),
    RgbColor(150, 0, 255),
    RgbColor(255, 255, 255),
  ];

  late final TextEditingController _nameCtrl;
  late List<RgbColor> _stops;
  int _selected = 0;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _stops = widget.initialStops.length >= _minStops
        ? widget.initialStops.take(_maxStops).toList()
        : [const RgbColor(255, 0, 128), const RgbColor(0, 220, 255)];
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Color get _selectedColor {
    final c = _stops[_selected];
    return Color.fromARGB(255, c.r, c.g, c.b);
  }

  HSVColor get _selectedHsv => HSVColor.fromColor(_selectedColor);

  void _setSelectedHsv(HSVColor hsv) {
    final c = hsv.toColor();
    setState(() {
      _stops[_selected] = RgbColor(
        (c.r * 255).round().clamp(0, 255),
        (c.g * 255).round().clamp(0, 255),
        (c.b * 255).round().clamp(0, 255),
      );
    });
  }

  void _addStop() {
    if (_stops.length >= _maxStops) return;
    LumisHaptics.tick();
    final insertAt = (_selected + 1).clamp(1, _stops.length);
    final a = _stops[insertAt - 1];
    final b = insertAt < _stops.length ? _stops[insertAt] : _stops.first;
    setState(() {
      _stops.insert(insertAt, RgbColor.lerp(a, b, 0.5));
      _selected = insertAt;
    });
  }

  void _removeStop() {
    if (_stops.length <= _minStops) return;
    LumisHaptics.tick();
    setState(() {
      _stops.removeAt(_selected);
      if (_selected >= _stops.length) _selected = _stops.length - 1;
    });
  }

  void _reverseStops() {
    LumisHaptics.tick();
    setState(() {
      _stops = _stops.reversed.toList();
      _selected = (_stops.length - 1) - _selected;
    });
  }

  void _shuffleVibrant() {
    LumisHaptics.tick();
    final rng = math.Random();
    final baseHue = rng.nextDouble() * 360.0;
    final count = _stops.length;
    setState(() {
      for (var i = 0; i < count; i++) {
        final hue = (baseHue + i * (180.0 / math.max(1, count - 1)) + rng.nextDouble() * 28 - 14) % 360.0;
        final c = HSVColor.fromAHSV(1, hue < 0 ? hue + 360 : hue, 0.95, 1.0).toColor();
        _stops[i] = RgbColor(
          (c.r * 255).round().clamp(0, 255),
          (c.g * 255).round().clamp(0, 255),
          (c.b * 255).round().clamp(0, 255),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hsv = _selectedHsv;
    final previewColors = _stops
        .map((c) => Color.fromARGB(255, c.r, c.g, c.b))
        .toList(growable: false);

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: Row(
        children: [
          const Icon(Icons.palette_outlined, size: 20),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Custom Gradient',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'Reverse stops',
            visualDensity: VisualDensity.compact,
            onPressed: _reverseStops,
            icon: const Icon(Icons.swap_horiz, size: 20),
          ),
          IconButton(
            tooltip: 'Shuffle vibrant palette',
            visualDensity: VisualDensity.compact,
            onPressed: _shuffleVibrant,
            icon: const Icon(Icons.auto_awesome_outlined, size: 19),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Live gradient preview bar
              Container(
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                  gradient: LinearGradient(colors: previewColors),
                ),
              ),
              const SizedBox(height: 12),

              // Gradient name input
              TextField(
                controller: _nameCtrl,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Gradient name *',
                  hintText: 'e.g. Cyberpunk, Warm Jazz',
                  errorText: _nameError,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 14),

              // Color stop selector row
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (var i = 0; i < _stops.length; i++)
                          GestureDetector(
                            onTap: () {
                              LumisHaptics.tick();
                              setState(() => _selected = i);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              width: i == _selected ? 34 : 28,
                              height: i == _selected ? 34 : 28,
                              decoration: BoxDecoration(
                                color: Color.fromARGB(
                                  255,
                                  _stops[i].r,
                                  _stops[i].g,
                                  _stops[i].b,
                                ),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: i == _selected
                                      ? scheme.onSurface
                                      : scheme.outlineVariant,
                                  width: i == _selected ? 3 : 1.2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Add stop',
                    visualDensity: VisualDensity.compact,
                    onPressed: _stops.length < _maxStops ? _addStop : null,
                    icon: const Icon(Icons.add, size: 18),
                  ),
                  const SizedBox(width: 4),
                  IconButton.outlined(
                    tooltip: 'Remove selected stop',
                    visualDensity: VisualDensity.compact,
                    onPressed: _stops.length > _minStops ? _removeStop : null,
                    icon: const Icon(Icons.remove, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // HSV sliders with live gradient tracks
              _GradientSlider(
                label: 'Hue',
                value: hsv.hue,
                max: 360,
                colors: const [
                  Color(0xFFFF0000),
                  Color(0xFFFFFF00),
                  Color(0xFF00FF00),
                  Color(0xFF00FFFF),
                  Color(0xFF0000FF),
                  Color(0xFFFF00FF),
                  Color(0xFFFF0000),
                ],
                onChanged: (v) => _setSelectedHsv(hsv.withHue(v)),
              ),
              const SizedBox(height: 10),
              _GradientSlider(
                label: 'Saturation',
                value: hsv.saturation,
                max: 1,
                colors: [
                  HSVColor.fromAHSV(1, hsv.hue, 0, hsv.value).toColor(),
                  HSVColor.fromAHSV(1, hsv.hue, 1, hsv.value).toColor(),
                ],
                onChanged: (v) => _setSelectedHsv(hsv.withSaturation(v)),
              ),
              const SizedBox(height: 10),
              _GradientSlider(
                label: 'Brightness',
                value: hsv.value,
                max: 1,
                colors: [
                  Colors.black,
                  HSVColor.fromAHSV(1, hsv.hue, hsv.saturation, 1).toColor(),
                ],
                onChanged: (v) => _setSelectedHsv(hsv.withValue(v)),
              ),
              const SizedBox(height: 14),

              // Quick color swatches
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final sw in _quickSwatches)
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        LumisHaptics.tick();
                        setState(() => _stops[_selected] = sw);
                      },
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: Color.fromARGB(255, sw.r, sw.g, sw.b),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.isEditing)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () {
              LumisHaptics.confirm();
              Navigator.pop(
                context,
                CustomGradientResult(
                  name: _nameCtrl.text.trim(),
                  stops: _stops,
                  deleted: true,
                ),
              );
            },
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final rawName = _nameCtrl.text.trim();
            if (rawName.isEmpty) {
              setState(() => _nameError = 'Gradient name is required.');
              return;
            }
            LumisHaptics.confirm();
            Navigator.pop(
              context,
              CustomGradientResult(
                name: rawName,
                stops: _stops,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _GradientSlider extends StatelessWidget {
  const _GradientSlider({
    required this.label,
    required this.value,
    required this.max,
    required this.colors,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double max;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 16,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
                gradient: LinearGradient(colors: colors),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 16,
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 10,
                  elevation: 2,
                ),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              ),
              child: Slider(
                value: value.clamp(0.0, max),
                max: max,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
