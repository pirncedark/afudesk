import 'package:afudesk/motor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('RustMotor dispose olay akışını kapatır ve yinelemeye dayanıklıdır', () async {
    final motor = RustMotor();
    var kapandi = false;
    final abonelik = motor.hostOlaylari.listen(
      (_) {},
      onDone: () => kapandi = true,
    );

    await motor.dispose();
    await motor.dispose();
    motor.arkaPlanBaslat();

    expect(kapandi, isTrue);
    await abonelik.cancel();
  });
}
