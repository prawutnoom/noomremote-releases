/// What to favour in a session. A profile is only a name for two settings the
/// engine already has, so choosing another frame rate afterwards simply leaves it.
enum PerformanceProfile {
  lowLatency('Ultra low latency', 'low-latency-profile-tip', 'low', 120),
  smooth('Smooth', 'smooth-profile-tip', 'balanced', 120),
  balanced('Balanced', 'balanced-profile-tip', 'balanced', 60),
  highQuality('High quality', 'high-quality-profile-tip', 'best', 60);

  final String label;
  final String tip;

  /// The value of the `image_quality` option.
  final String quality;

  /// The value of the `custom-fps` option.
  final int fps;

  const PerformanceProfile(this.label, this.tip, this.quality, this.fps);

  static PerformanceProfile? of(String? quality, int? fps) {
    for (final profile in values) {
      if (profile.quality == quality && profile.fps == fps) return profile;
    }
    return null;
  }
}
