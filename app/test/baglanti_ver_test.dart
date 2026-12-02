import 'dart:async';

import 'package:afudesk/motor.dart';
import 'package:afudesk/sayfalar/baglanti_ver.dart';
import 'package:afudesk/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sahte_motor.dart';

class _TestRustMotor extends RustMotor {
  _TestRustMotor({
    super.varsayilanCihazAdi,
    super.ayarOku,
    super.ayarYaz,
    super.hostKodAcIslemi,
    super.hostDurdurIslemi,
    super.hostBaslatAkisi,
  });

  @override
  List<KayitliCihaz> guvenilenCihazlar() => const [];

  @override
  Future<Set<String>> cevrimiciKimlikler() async => const {};
}

void main() {
  testWidgets(
    'durdu olayı kod ve parola ekranını temizleyip durdu durumunu gösterir',
    (t) async {
      final m = SahteMotor();
      await t.pumpWidget(
        MaterialApp(
          theme: afuTema(),
          home: BaglantiVerSayfasi(motor: m),
        ),
      );

      m.host.add(
        const HostOlay(
          'hazir',
          kod: 'AFU2.olu-kod',
          parola: '654321',
          erisim: 'İnternetten ulaşılabilir',
        ),
      );
      await t.pump();
      expect(find.byKey(const Key('ver_kod')), findsOneWidget);
      expect(find.byKey(const Key('ver_parola')), findsOneWidget);

      m.host.add(const HostOlay('durdu'));
      await t.pump();

      expect(find.byKey(const Key('ver_durdu')), findsOneWidget);
      expect(find.text('Bağlantı durduruldu'), findsOneWidget);
      expect(find.byKey(const Key('ver_kod')), findsNothing);
      expect(find.byKey(const Key('ver_parola')), findsNothing);
      expect(find.text('AFU2.olu-kod'), findsNothing);
      expect(find.text('654321'), findsNothing);
      expect(find.byKey(const Key('ver_sure')), findsNothing);

      await t.pump(const Duration(seconds: 2));
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('ver_durdu')), findsOneWidget);
      expect(find.byKey(const Key('ver_kod')), findsNothing);

      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'hazırlanıyor aşamasında durdu olayı dönen göstergeyi kapatıp durdu gösterir',
    (t) async {
      final m = SahteMotor();
      await t.pumpWidget(
        MaterialApp(
          theme: afuTema(),
          home: BaglantiVerSayfasi(motor: m),
        ),
      );
      expect(find.text('Bağlantı hazırlanıyor…'), findsOneWidget);

      m.host.add(const HostOlay('durdu'));
      await t.pump();

      expect(find.text('Bağlantı hazırlanıyor…'), findsNothing);
      expect(find.byKey(const Key('ver_durdu')), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'bağlı aşamada durdu olayı bağlı ekranını temizler ve yeniden başlat yeni kod alır',
    (t) async {
      final m = SahteMotor();
      await t.pumpWidget(
        MaterialApp(
          theme: afuTema(),
          home: BaglantiVerSayfasi(motor: m),
        ),
      );

      m.host.add(
        const HostOlay(
          'hazir',
          kod: 'AFU2.eski-kod',
          parola: '111222',
          erisim: 'İnternetten ulaşılabilir',
        ),
      );
      await t.pump();

      m.host.add(
        const HostOlay(
          'baglandi',
          ad: 'Veli',
          kontrol: true,
          pano: true,
          dosya: true,
          oyunKolu: true,
        ),
      );
      await t.pump();
      m.host.add(const HostOlay('dosya', ad: 'not.txt', yol: '/tmp/not.txt'));
      m.host.add(const HostOlay('uyari', metin: 'ViGEmBus gerekli'));
      await t.pump();
      expect(find.byKey(const Key('ver_bagli')), findsOneWidget);
      expect(find.byKey(const Key('ver_alinanlar')), findsOneWidget);
      expect(find.byKey(const Key('ver_kol_surucu_kur')), findsOneWidget);

      m.host.add(const HostOlay('durdu'));
      await t.pump();

      expect(find.byKey(const Key('ver_durdu')), findsOneWidget);
      expect(find.byKey(const Key('ver_bagli')), findsNothing);
      expect(find.byKey(const Key('ver_kes')), findsNothing);
      expect(find.byKey(const Key('ver_alinanlar')), findsNothing);
      expect(find.byKey(const Key('ver_kol_surucu_kur')), findsNothing);

      final oncekiBaslat = m.cagrilar
          .where((c) => c.startsWith('hostBaslat'))
          .length;
      await t.tap(find.byKey(const Key('ver_yeniden_baslat')));
      await t.pump();
      expect(
        m.cagrilar.where((c) => c.startsWith('hostBaslat')).length,
        oncekiBaslat + 1,
      );
      expect(find.text('Bağlantı hazırlanıyor…'), findsOneWidget);
      expect(find.text('AFU2.eski-kod'), findsNothing);

      m.host.add(
        const HostOlay(
          'hazir',
          kod: 'AFU2.yeni-kod',
          parola: '999888',
          erisim: 'İnternetten ulaşılabilir',
        ),
      );
      await t.pump();
      expect(find.text('AFU2.yeni-kod'), findsOneWidget);
      expect(find.text('999888'), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('sayfa kapandıktan sonra gelen durdu olayı hata vermez', (t) async {
    final m = SahteMotor();
    await t.pumpWidget(
      MaterialApp(
        theme: afuTema(),
        home: BaglantiVerSayfasi(motor: m),
      ),
    );
    await t.pumpWidget(const SizedBox.shrink());

    m.host.add(const HostOlay('durdu'));
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'RustMotor arkaPlanDuraklat sonrası BaglantiVerSayfasi ölü kodu silip durdu gösterir',
    (t) async {
      final akislar = <StreamController<HostOlay>>[];
      final motor = _TestRustMotor(
        varsayilanCihazAdi: () => 'TEST-PC',
        ayarOku: (_) async => null,
        ayarYaz: (_, _) async {},
        hostKodAcIslemi: ({required acik}) {},
        hostDurdurIslemi: () async {},
        hostBaslatAkisi: ({required ad, required parola, required upnp}) {
          final c = StreamController<HostOlay>(sync: true);
          akislar.add(c);
          return c.stream;
        },
      );

      await t.pumpWidget(
        MaterialApp(
          theme: afuTema(),
          home: BaglantiVerSayfasi(motor: motor),
        ),
      );
      akislar.single.add(
        const HostOlay(
          'hazir',
          kod: 'AFU2.tepsi-test',
          parola: '321456',
          erisim: 'İnternetten ulaşılabilir',
        ),
      );
      await t.pump();
      expect(find.text('AFU2.tepsi-test'), findsOneWidget);
      expect(find.text('321456'), findsOneWidget);

      await motor.arkaPlanDuraklat();
      await t.pump();

      expect(find.byKey(const Key('ver_durdu')), findsOneWidget);
      expect(find.text('AFU2.tepsi-test'), findsNothing);
      expect(find.text('321456'), findsNothing);

      await t.pumpWidget(const SizedBox.shrink());
      for (final c in akislar) {
        unawaited(c.close());
      }
      await motor.dispose();
    },
  );
}
