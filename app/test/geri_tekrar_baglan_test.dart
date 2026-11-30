import 'dart:async';
import 'dart:typed_data';

import 'package:afudesk/hesap/gercek_hesap_servisi.dart';
import 'package:afudesk/main.dart';
import 'package:afudesk/motor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sahte_motor.dart';

// Kullanıcı hatası (30 Kas): oturumdan geri çıkıp aynı bilgisayara yeniden
// bağlanınca her denemede "Bağlantı kapandı." çıkıyordu.
void main() {
  testWidgets('geri çıkıp aynı bilgisayara tekrar bağlanılır', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final motor = SahteMotor()..dokunmatik = true;
    final akislar = <StreamController<IzleyiciOlay>>[];
    final servis = GercekHesapServisi(
      islem: (op, _) async => switch (op) {
        'baslat' => '{"url":"https://accounts.google.com/"}',
        'tamamla' => '{"ad":"Hesabım"}',
        'liste' => '[{"id":"ev","ad":"Ev bilgisayarı","cevrimici":true}]',
        _ => '{}',
      },
      googleBaglan: (id) {
        final c = StreamController<IzleyiciOlay>();
        akislar.add(c);
        return c.stream;
      },
      kes: () async {},
      hostOlaylari: motor.hostOlaylari,
      platformGirisi: (nonce, {bool sessiz = false}) async => {},
      tarayiciAc: (_) async => true,
    );
    addTearDown(servis.dispose);
    addTearDown(() async => t.pumpWidget(const SizedBox.shrink()));
    await t.pumpWidget(AfuDeskUygulama(motor: motor, hesapServisi: servis));
    await t.tap(find.text('Google ile giriş yap'));
    await t.pumpAndSettle();

    for (var tur = 1; tur <= 3; tur++) {
      await servis.baglan('ev');
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(akislar, hasLength(tur), reason: 'tur $tur: yeni bağlantı açılmalı');
      final c = akislar.last;
      c.add(IzleyiciOlay('bekliyor', ad: 'Ev bilgisayarı'));
      c.add(IzleyiciOlay('kabul', kontrol: true, genislik: 64, yukseklik: 48));
      await t.pump();
      await t.runAsync(() async => c.add(IzleyiciOlay(
            'kare',
            genislik: 64,
            yukseklik: 48,
            rgba: Uint8List.fromList(List.filled(64 * 48 * 4, 200)),
          )));
      for (var i = 0; i < 100 && find.byKey(const Key('oturum_kare')).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
      expect(find.text('Bağlantı kapandı.'), findsNothing, reason: 'tur $tur');
      expect(find.byKey(const Key('oturum_kare')), findsOneWidget, reason: 'tur $tur');

      // Android geri tuşu: oturumdan çık, listeye dön.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      // Gerçek çekirdek: sayfa kapanınca bağlantı kapanır, akış biter.
      await c.close();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('oturum_kare')), findsNothing, reason: 'tur $tur: geri çıkılmalı');
    }
  });
}
