import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/student_promotion_repository.dart';

void main(){
  test('promotion year must be consecutive and historical periods are inclusive',(){
    expect(StudentPromotionRepository.validYear('2026–2027'),isTrue);
    expect(StudentPromotionRepository.validYear('2026-2027'),isTrue);
    expect(StudentPromotionRepository.validYear('2026-2029'),isFalse);
    expect(StudentPromotionRepository.validYear(''),isFalse);
    expect(StudentPromotionRepository.inPeriod('2026-10-01','2026-10-01','2026-11-29'),isTrue);
    expect(StudentPromotionRepository.inPeriod('2026-09-30','2026-10-01','2026-11-29'),isFalse);
    expect(StudentPromotionRepository.inPeriod('2026-12-01','2026-10-01','2026-11-29'),isFalse);
  });
}
