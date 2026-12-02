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

  test('RustMotor gelenBaglantiHazir kapali kaydini yukleyince arka plani acmaz', () async {
    final depo = <String, String>{};
    final ilk = RustMotor(
      ayarOku: (k) async => depo[k],
      ayarYaz: (k, v) async => depo[k] = v,
    );
    await ilk.gelenBaglantiAyarla(false);
    expect(depo['gelenBaglantiHazir'], 'false');
    expect(ilk.arkaPlanAcik, isFalse);
    await ilk.dispose();

    final ikinci = RustMotor(
      ayarOku: (k) async => depo[k],
      ayarYaz: (k, v) async => depo[k] = v,
    );
    await ikinci.cihazAdiYukle();
    ikinci.arkaPlanBaslat();
    expect(ikinci.arkaPlanAcik, isFalse);
    await ikinci.dispose();
  });
}
