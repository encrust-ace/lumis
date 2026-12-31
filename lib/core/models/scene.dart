/// Real-time audio-reactive effects rendered in the DSP Isolate.
enum EffectMode {
  scroll(
    'Scroll',
    'Gradient waves shooting outward on every beat',
    true,
  ),
  energy(
    'Energy',
    'Center-out bass meter with peak-hold & beat flash',
    true,
  ),
  wavelength(
    'Spectrum',
    'High-contrast bass → mid → high equalizer gradient',
    true,
  ),
  beatPulse(
    'Pulse',
    'Whole-strip beat flash with silky exponential decay',
    true,
  ),
  fade('Gradient Fade', 'Smooth flowing multi-stop gradient (no audio)', false),
  solid('Single Color', 'Steady solid color wash', false),
  off('Off', 'Blackout all streaming targets', false);

  const EffectMode(this.label, this.description, this.isAudioReactive);
  final String label;
  final String description;
  final bool isAudioReactive;

  /// Parses an [EffectMode] name from JSON, migrating removed legacy modes
  /// (`power` → `energy`, `bars` → `wavelength`) transparently.
  static EffectMode fromName(String? name, {EffectMode fallback = off}) {
    switch (name) {
      case 'power':
        return energy;
      case 'bars':
        return wavelength;
      default:
        return values.firstWhere(
          (e) => e.name == name,
          orElse: () => fallback,
        );
    }
  }
}
