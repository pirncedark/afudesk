import 'dart:io';
import 'dart:ui' as ui;

import 'package:afudesk/bilesenler/oturum_hareketi.dart';
import 'package:afudesk/motor.dart';
import 'package:afudesk/oyun_kolu.dart';
import 'package:afudesk/sayfalar/oturum.dart';
import 'package:afudesk/sayfalar/terminal_modu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sahte_motor.dart';

Uint8List _gri(int g, int y) => Uint8List.fromList(List.filled(g * y * 4, 128));

Future<void> _kareBekle(
  WidgetTester t,
  SahteMotor m, {
  Key anahtar = const Key('oturum_kare'),
  int genislik = 200,
  int yukseklik = 100,
}) async {
  await t.runAsync(() async {
    m.izleyici.add(
      IzleyiciOlay(
        'kare',
        genislik: genislik,
        yukseklik: yukseklik,
        rgba: _gri(genislik, yukseklik),
      ),
    );
  });
  await _bekleAnahtar(t, anahtar);
}

Future<void> _bekleAnahtar(WidgetTester t, Key anahtar) async {
  await t.pump();
  for (var i = 0; i < 200 && find.byKey(anahtar).evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
  await t.pump();
}

void _arkaPlanaAl(WidgetTester t) {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

void _onPlanaDon(WidgetTester t) {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  testWidgets('Oturumun açılış ve dönüşteki ilk karesi içerik çizer', (t) async {
    final m = SahteMotor()..dokunmatik = true;
    final alan = GlobalKey();
    Future<void> cizimiDogrula() async {
      final sinir = alan.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final renkler = await t.runAsync(() async {
        final resim = await sinir.toImage(pixelRatio: 0.5);
        try {
          final veri = await resim.toByteData(format: ui.ImageByteFormat.rawRgba);
          return veri!.buffer.asUint32List().toSet().length;
        } finally {
          resim.dispose();
        }
      });
      expect(t.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(renkler, greaterThan(1));
    }

    await t.pumpWidget(RepaintBoundary(
      key: alan,
      child: MaterialApp(home: OturumSayfasi(motor: m)),
    ));
    expect(find.text('Bağlanılıyor…'), findsOneWidget);
    await cizimiDogrula();
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
    await t.pump();
    await _kareBekle(t, m);
    expect(find.byKey(const Key('oturum_kare')), findsOneWidget);
    _arkaPlanaAl(t);
    _onPlanaDon(t);
    await t.pump();
    await cizimiDogrula();
    await _bekleAnahtar(t, const Key('oturum_kare'));
    expect(find.byKey(const Key('oturum_kare')), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final dokunmatik in [false, true]) {
    testWidgets(
      'paused -> resumed hatasiz doner ve goruntuyu yeniden cizer (dokunmatik=$dokunmatik)',
      (t) async {
        final m = SahteMotor()..dokunmatik = dokunmatik;
        await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
        m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
        await t.pump();

        await _kareBekle(t, m);
        expect(find.byKey(const Key('oturum_kare')), findsOneWidget);
        final ilkOnay = m.kareOnayi;
        expect(ilkOnay, greaterThan(0));

        _arkaPlanaAl(t);
        expect(t.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);

        // Arka plandayken gelen kare GPU dokusu biriktirmez, onbellege alinir.
        await t.runAsync(() async {
          m.izleyici.add(
            IzleyiciOlay(
              'kare',
              genislik: 200,
              yukseklik: 100,
              rgba: _gri(200, 100),
            ),
          );
        });

        m.cagrilar.clear();
        _onPlanaDon(t);
        await _bekleAnahtar(t, const Key('oturum_kare'));

        expect(t.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.byKey(const Key('oturum_kare')), findsOneWidget);
        expect(m.cagrilar, contains('izleyiciCanlandir'));
        expect(m.kareOnayi, greaterThan(ilkOnay));

        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('terminal modunda paused -> resumed hatasiz doner', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 850);
    addTearDown(t.view.reset);
    final m = SahteMotor();
    await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
    await t.pump();

    await t.tap(find.byKey(const Key('oturum_terminal')));
    m.izleyici.add(
      IzleyiciOlay(
        'terminal_liste',
        metin: '[{"id":42,"baslik":"Kod","uygulama":"PowerShell"}]',
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Kod').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    m.izleyici.add(IzleyiciOlay('terminal_durum', metin: 'acik'));
    await t.pump();

    await _kareBekle(
      t,
      m,
      anahtar: const Key('terminal_kare'),
      genislik: 100,
      yukseklik: 200,
    );
    expect(find.byKey(const Key('terminal_modu')), findsOneWidget);
    expect(find.byKey(const Key('terminal_kare')), findsOneWidget);

    _arkaPlanaAl(t);
    await t.runAsync(() async {
      m.izleyici.add(
        IzleyiciOlay('kare', genislik: 200, yukseklik: 100, rgba: _gri(200, 100)),
      );
    });

    m.cagrilar.clear();
    _onPlanaDon(t);
    await _bekleAnahtar(t, const Key('terminal_kare'));

    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byKey(const Key('terminal_modu')), findsOneWidget);
    expect(find.byKey(const Key('terminal_kare')), findsOneWidget);
    expect(m.cagrilar, contains('izleyiciCanlandir'));

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'yeniden baglanma durumunda paused -> resumed izleyiciYenidenBaglan cagirir',
    (t) async {
      t.view.physicalSize = const Size(1200, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final m = SahteMotor();
      await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
      m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
      await t.pump();
      m.izleyici.add(
        IzleyiciOlay('yeniden', metin: 'Bağlantı koptu, yeniden bağlanılıyor…'),
      );
      await t.pump();

      _arkaPlanaAl(t);
      m.cagrilar.clear();
      _onPlanaDon(t);
      await t.pump();

      expect(t.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.byKey(const Key('oturum_mesaj')), findsNothing);
      expect(m.cagrilar, contains('izleyiciYenidenBaglan'));

      m.izleyici.add(IzleyiciOlay('istatistik', rttMs: 25, fps: 60));
      await _kareBekle(t, m);
      expect(find.byKey(const Key('oturum_kare')), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'arka planda baglanti koparsa resumed olunca otomatik yeniden baglanir',
    (t) async {
      final m = SahteMotor();
      var baglantiSayisi = 0;
      await t.pumpWidget(
        MaterialApp(
          home: OturumSayfasi(
            motor: m,
            baglantiAc: () {
              baglantiSayisi++;
              return m.izleyici.stream;
            },
          ),
        ),
      );
      m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
      await t.pump();
      await _kareBekle(t, m);
      expect(baglantiSayisi, 1);

      _arkaPlanaAl(t);
      m.izleyici.add(IzleyiciOlay('koptu', metin: 'Bağlantı kapandı.'));

      expect(find.byKey(const Key('oturum_mesaj')), findsNothing);

      _onPlanaDon(t);
      await t.pump();
      expect(baglantiSayisi, 2);

      m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
      await _kareBekle(t, m);
      expect(t.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.byKey(const Key('oturum_kare')), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('dispose olmus kare ve sifir boyutlu alan hata vermez', (t) async {
    final kayit = ui.PictureRecorder();
    ui.Canvas(kayit);
    final resim = kayit.endRecording();
    final kare = resim.toImageSync(100, 100);
    resim.dispose();
    kare.dispose();

    void bos() {}
    await t.pumpWidget(
      MaterialApp(
        home: TerminalModu(
          kare: kare,
          yaziAlani: const SizedBox(height: 1),
          ctrl: false,
          klavyeAcik: false,
          kapat: bos,
          klavye: bos,
          ctrlDegistir: bos,
          kopyayiKes: bos,
          ctrlP: bos,
          yapistir: bos,
          tus: (_) {},
          basKonus: (_) {},
          konum: (_, _) {},
          fare: (_) {},
          kaydir: (_) {},
        ),
      ),
    );
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byType(AltinHalka), findsOneWidget);

    final kayit2 = ui.PictureRecorder();
    ui.Canvas(kayit2);
    final resim2 = kayit2.endRecording();
    final gecerli = resim2.toImageSync(100, 100);
    addTearDown(gecerli.dispose);
    addTearDown(resim2.dispose);

    await t.pumpWidget(
      MaterialApp(
        home: SizedBox.shrink(
          child: TerminalModu(
            kare: gecerli,
            yaziAlani: const SizedBox(height: 1),
            ctrl: false,
            klavyeAcik: false,
            kapat: bos,
            klavye: bos,
            ctrlDegistir: bos,
            kopyayiKes: bos,
            ctrlP: bos,
            yapistir: bos,
            tus: (_) {},
            basKonus: (_) {},
            konum: (_, _) {},
            fare: (_) {},
            kaydir: (_) {},
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
  });

  testWidgets('kopup yeniden baglaninca dosya aktarimi takili kalmaz', (
    t,
  ) async {
    final m = SahteMotor()..secilecekDosya = '/tmp/a.bin';
    var baglanti = 0;
    await t.pumpWidget(
      MaterialApp(
        home: OturumSayfasi(
          motor: m,
          baglantiAc: () {
            baglanti++;
            return m.izleyici.stream;
          },
        ),
      ),
    );
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true));
    await t.pump();
    await t.tap(find.byKey(const Key('oturum_dosya_gonder')));
    await t.pump();
    expect(find.byKey(const Key('oturum_dosya_ilerleme')), findsOneWidget);

    m.izleyici.add(IzleyiciOlay('koptu', metin: 'Bağlantı koptu.'));
    await t.pump();
    await t.tap(find.byKey(const Key('oturum_tekrar_baglan')));
    await t.pump();
    expect(baglanti, 2);
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true));
    await t.pump();
    expect(find.byKey(const Key('oturum_dosya_ilerleme')), findsNothing);
    expect(
      t.widget<OutlinedButton>(find.byKey(const Key('oturum_dosya_gonder'))).onPressed,
      isNotNull,
    );
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('oyun kolu katmani kapaninca veya arka plana gidince notr gonderir', (
    t,
  ) async {
    final m = SahteMotor()..dokunmatik = true;
    await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, oyunKolu: true));
    await t.pump();
    await t.tap(find.byKey(const Key('oturum_oyun_kolu')));
    await t.pump();

    final aDugme = find.byKey(const ValueKey('kol_a'));
    final tut = await t.startGesture(t.getCenter(aDugme));
    await t.pump();
    expect(m.oyunKoluDurumlari.last.dugmeler, isNonZero);

    await t.tap(find.byKey(const Key('oturum_oyun_kolu')));
    await t.pump();
    expect(m.oyunKoluDurumlari.last, const OyunKoluDurumu());

    await tut.cancel();
    await t.tap(find.byKey(const Key('oturum_oyun_kolu')));
    await t.pump();
    final tut2 = await t.startGesture(t.getCenter(find.byKey(const ValueKey('kol_a'))));
    await t.pump();
    expect(m.oyunKoluDurumlari.last.dugmeler, isNonZero);

    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(m.oyunKoluDurumlari.last, const OyunKoluDurumu());
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tut2.cancel();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Google akis-ici yeniden baglanmada dosya aktarimi sifirlanir', (
    t,
  ) async {
    final m = SahteMotor()..secilecekDosya = '/tmp/rapor.pdf';
    await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true));
    await t.pump();
    await t.tap(find.byKey(const Key('oturum_dosya_gonder')));
    await t.pump();
    expect(find.byKey(const Key('oturum_dosya_ilerleme')), findsOneWidget);

    // Akış kapanmadan 'yeniden' ve yeni 'kabul' gelir (Google otomatik yeniden bağlanma).
    m.izleyici.add(IzleyiciOlay('yeniden', metin: 'Yeniden bağlanılıyor…'));
    await t.pump();
    expect(find.byKey(const Key('oturum_dosya_ilerleme')), findsNothing);

    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true));
    await t.pump();
    expect(
      t.widget<OutlinedButton>(find.byKey(const Key('oturum_dosya_gonder'))).onPressed,
      isNotNull,
    );
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('yeniden kabulde oyun kolu izni kalkarsa katman kapanir ve dokunma calisir', (
    t,
  ) async {
    final m = SahteMotor()..dokunmatik = true;
    await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, oyunKolu: true));
    await _kareBekle(t, m);

    await t.tap(find.byKey(const Key('oturum_oyun_kolu')));
    await t.pump();
    expect(find.byKey(const Key('dokunmatik_oyun_kolu_katmani')), findsOneWidget);

    // Karşı taraf yeni kabulde oyun kolu iznini kapattı.
    m.izleyici.add(IzleyiciOlay('yeniden', metin: 'Yeniden bağlanılıyor…'));
    await t.pump();
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, oyunKolu: false));
    await t.pump();

    expect(find.byKey(const Key('dokunmatik_oyun_kolu_katmani')), findsNothing);
    expect(
      t.widget<FilledButton>(find.byKey(const Key('oturum_oyun_kolu'))).onPressed,
      isNull,
    );
    m.girdiler.clear();
    await t.tapAt(t.getRect(find.byKey(const Key('oturum_ekran'))).center);
    await t.pump();
    expect(m.girdiler.where((g) => g.tur == 'fare'), isNotEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pano gorseli reddedilince veya yeniden baglanmada gecici PNG temizlenir', (
    t,
  ) async {
    Uint8List? panoVerisi;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('afudesk/pano'), (c) async {
          if (c.method == 'gorselAl') return panoVerisi;
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('afudesk/pano'), null);
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (c) async {
          if (c.method == 'Clipboard.getData') return <String, dynamic>{'text': ''};
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final m = SahteMotor()..dokunmatik = true;
    await t.pumpWidget(MaterialApp(home: OturumSayfasi(motor: m)));
    m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true));
    await t.pump();
    await t.tap(find.byKey(const Key('oturum_terminal')));
    m.izleyici.add(IzleyiciOlay('terminal_liste', metin: '[]'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.text('Yeni terminal aç'));
    await t.pump();
    m.izleyici.add(IzleyiciOlay('terminal_durum', metin: 'acik'));
    await t.pump();

    await t.ensureVisible(find.byKey(const Key('terminal_gorsel_yapistir')));
    await t.pump();
    panoVerisi = null;
    await t.tap(find.byKey(const Key('terminal_gorsel_yapistir')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(m.gonderilenDosyalar, isEmpty);

    panoVerisi = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
    await t.tap(find.byKey(const Key('terminal_gorsel_yapistir')));
    await t.pump();
    for (var i = 0; i < 40 && m.gonderilenDosyalar.isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(m.gonderilenDosyalar, hasLength(1));
    final geciciYol = m.gonderilenDosyalar.single;
    expect(File(geciciYol).existsSync(), isTrue);

    m.izleyici.add(IzleyiciOlay('yeniden', metin: 'Yeniden bağlanılıyor…'));
    await t.pump();
    expect(File(geciciYol).existsSync(), isFalse);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
