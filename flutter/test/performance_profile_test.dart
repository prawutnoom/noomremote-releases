import 'package:flutter_hbb/models/performance_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every profile is recognised by the two settings it stands for', () {
    for (final profile in PerformanceProfile.values) {
      expect(PerformanceProfile.of(profile.quality, profile.fps), profile);
    }
  });

  test('another frame rate leaves the profile', () {
    expect(PerformanceProfile.of(PerformanceProfile.balanced.quality, 90),
        isNull);
  });
}
