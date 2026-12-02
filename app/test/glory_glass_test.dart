import 'dart:io';
import 'dart:typed_data';

import 'package:afudesk/bilesenler/oyun_kolu_katmani.dart';
import 'package:afudesk/bilesenler/oturum_hareketi.dart';
import 'package:afudesk/guncelleme.dart';
import 'package:afudesk/hesap/hesap_servisi.dart';
import 'package:afudesk/main.dart';
import 'package:afudesk/motor.dart';
import 'package:afudesk/sayfalar/ayarlar.dart';
import 'package:afudesk/sayfalar/baglanti_ver.dart';
import 'package:afudesk/sayfalar/oturum.dart';
import 'package:afudesk/sayfalar/terminal_modu.dart';
import 'package:afudesk/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sahte_hesap_servisi.dart';
import 'sahte_motor.dart';

class _SayacliGuncelleyici extends Guncelleyici {
  @override
  Future<String> surum() async => '1.10.23+37';

  @override
  Future<Guncelleme?> kontrol() async => null;
}

void main() {
  tearDown(() {
    temaModuBildirici.value = ThemeMode.dark;
  });

  group('Glory Glass tema ve CamKatman', () {
    test(
      'koyu ve acik tema #FFC800, yuksek sigma ve 48dp dokunma alani saglar',
      () {
        final koyu = afuTema();
        final acik = afuAcikTema();
        expect(koyu.brightness, Brightness.dark);
        expect(acik.brightness, Brightness.light);
        expect(koyu.colorScheme.primary, Renk.vurgu);
        expect(acik.colorScheme.primary, Renk.vurgu);
        final koyuCam = koyu.extension<GloryCamTemasi>()!;
        final acikCam = acik.extension<GloryCamTemasi>()!;
        expect(koyuCam.bulaniklik, greaterThanOrEqualTo(20));
        expect(koyuCam.yuzenBulaniklik, greaterThan(koyuCam.bulaniklik));
        expect(acikCam.bulaniklik, greaterThanOrEqualTo(20));
        expect(koyu.materialTapTargetSize, MaterialTapTargetSize.padded);
        for (final stil in [
          koyu.filledButtonTheme.style,
          koyu.outlinedButtonTheme.style,
          koyu.textButtonTheme.style,
          koyu.iconButtonTheme.style,
        ]) {
          expect(stil?.minimumSize?.resolve({}), const Size(48, 48));
        }
      },
    );

    testWidgets(
      'Katman 0/1/2 CamKatman tum ekranlarda cizilir ve 48dp dokunma saglar',
      (t) async {
        t.view.physicalSize = const Size(1000, 1600);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        for (final mod in [ThemeMode.dark, ThemeMode.light]) {
          temaModuBildirici.value = mod;
          final m = SahteMotor();
          await t.pumpWidget(AfuDeskUygulama(motor: m));
          expect(find.byKey(const Key('ana_logo')), findsOneWidget);
          expect(find.byType(GloryZemin), findsOneWidget);
          expect(find.byType(CamKatman), findsWidgets);
          expect(find.byType(BackdropFilter), findsWidgets);

          final afuCip = t.getSize(find.byKey(const Key('afu_AfuDM')));
          expect(afuCip.width, greaterThanOrEqualTo(48));
          expect(afuCip.height, greaterThanOrEqualTo(48));
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox.shrink());
        }

        // Oyun kolu ve Terminal modu ortak CamKatman kullanir
        await t.pumpWidget(
          MaterialApp(
            theme: afuTema(),
            home: Scaffold(body: OyunKoluKatmani(onChanged: (_) {})),
          ),
        );
        expect(find.byType(CamKatman), findsWidgets);
        expect(
          t.getSize(find.byKey(const Key('oyun_kolu_tus_a'))).shortestSide,
          greaterThanOrEqualTo(48),
        );
        await t.pumpWidget(
          MaterialApp(
            theme: afuTema(),
            home: TerminalModu(
              kare: null,
              yaziAlani: const SizedBox.shrink(),
              ctrl: false,
              klavyeAcik: false,
              kapat: () {},
              klavye: () {},
              ctrlDegistir: () {},
              kopyayiKes: () {},
              ctrlP: () {},
              yapistir: () {},
              tus: (_) {},
              basKonus: (_) {},
              konum: (_, _) {},
              fare: (_) {},
              kaydir: (_) {},
            ),
          ),
        );
        expect(find.byType(CamKatman), findsWidgets);
        expect(find.byType(GloryZemin), findsOneWidget);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('Reduce Motion acikken sayfa gecisleri animasyonsuzdur', (
      t,
    ) async {
      late bool azalt;
      await t.pumpWidget(
        MaterialApp(
          theme: afuTema(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Builder(
            builder: (context) {
              azalt = hareketAzaltMi(context);
              return Scaffold(
                body: FilledButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const Scaffold(body: Text('Hedef')),
                    ),
                  ),
                  child: const Text('Git'),
                ),
              );
            },
          ),
        ),
      );
      expect(azalt, isTrue);
      await t.tap(find.text('Git'));
      await t.pump();
      await t.pump();
      // 0ms gecmesine ragmen Fade/Opacity sarmalayicisi olmadan dogrudan cizilir.
      expect(find.text('Hedef'), findsOneWidget);
      expect(find.byType(Opacity), findsNothing);
    });
  });

  group('Logo ve ikon varliklari', () {
    test('SVG, Android launcher ikonlari ve Windows ICO mevcuttur', () {
      final svg = File('assets/logo.svg');
      expect(svg.existsSync(), isTrue);
      final svgText = svg.readAsStringSync();
      expect(svgText, contains('<svg'));
      expect(svgText, contains('#FFC800'));

      for (final folder in [
        'mipmap-mdpi',
        'mipmap-hdpi',
        'mipmap-xhdpi',
        'mipmap-xxhdpi',
        'mipmap-xxxhdpi',
      ]) {
        final png = File('android/app/src/main/res/$folder/ic_launcher.png');
        expect(png.existsSync(), isTrue, reason: folder);
        final bytes = png.readAsBytesSync();
        expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      }

      expect(
        File(
          'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml',
        ).existsSync(),
        isTrue,
      );
      expect(
        File(
          'android/app/src/main/res/drawable/ic_launcher_foreground.xml',
        ).existsSync(),
        isTrue,
      );

      final ico = File('windows/runner/resources/app_icon.ico');
      expect(ico.existsSync(), isTrue);
      final bytes = ico.readAsBytesSync();
      final bd = ByteData.sublistView(bytes);
      expect(bd.getUint16(0, Endian.little), 0);
      expect(bd.getUint16(2, Endian.little), 1);
      expect(bd.getUint16(4, Endian.little), 7);
    });
  });

  group('Yeni eklenen UI ozellikleri', () {
    testWidgets('kayitli cihazda Terminal acma ve liste yenileme dugmesi', (
      t,
    ) async {
      t.view.physicalSize = const Size(420, 960);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final m = SahteMotor()
        ..kayitli.add(KayitliCihaz('pc-1', 'Ofis PC', DateTime.now()));
      await t.pumpWidget(AfuDeskUygulama(motor: m));
      await t.ensureVisible(find.byKey(const Key('kayitli_yenile')));
      await t.tap(find.byKey(const Key('kayitli_yenile')));
      await t.pump();

      await t.ensureVisible(find.byKey(const Key('kayitli_terminal_0')));
      await t.tap(find.byKey(const Key('kayitli_terminal_0')));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      expect(m.cagrilar, contains('kayitliBaglan:pc-1'));
      m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
      await t.pump();
      expect(m.girdiler.where((g) => g.tur == 'terminal_liste'), isNotEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'baglanti ver: surucu kurma, dosya/klasor acma, guvenilen yenileme ve gelismis ayarlar',
      (t) async {
        t.view.physicalSize = const Size(1200, 1200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        final m = SahteMotor()
          ..guvenilen.add(KayitliCihaz('tel-1', 'Telefon', DateTime.now()));
        await t.pumpWidget(
          MaterialApp(
            theme: afuTema(),
            home: BaglantiVerSayfasi(motor: m),
          ),
        );
        m.host.add(
          const HostOlay(
            'hazir',
            kod: 'AFU2.test',
            parola: '123456',
            erisim: 'İnternetten ulaşılabilir',
          ),
        );
        await t.pump();

        expect(find.byKey(const Key('guvenilen_yenile')), findsOneWidget);
        expect(find.byKey(const Key('ver_otomatik_port')), findsNothing);

        await t.ensureVisible(find.byKey(const Key('ver_gelismis')));
        await t.tap(find.byKey(const Key('ver_gelismis')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('ver_otomatik_port')), findsOneWidget);
        expect(find.byKey(const Key('ver_ozel_parola')), findsOneWidget);
        expect(find.byKey(const Key('ver_kod_yenile')), findsOneWidget);

        await t.tap(find.byKey(const Key('ver_otomatik_port')));
        await t.pump();
        expect(m.sonHostUpnp, isFalse);

        await t.enterText(find.byKey(const Key('ver_ozel_parola')), '778899');
        await t.tap(find.byKey(const Key('ver_ozel_uygula')));
        await t.pump();
        expect(m.sonHostParola, '778899');

        expect(m.yeniKodIstendi, isFalse);
        final oncekiBaslat = m.cagrilar
            .where((c) => c.startsWith('hostBaslat'))
            .length;
        await t.tap(find.byKey(const Key('ver_kod_yenile')));
        await t.pump();
        expect(m.yeniKodIstendi, isTrue);
        expect(
          m.cagrilar.where((c) => c.startsWith('hostBaslat')).length,
          greaterThan(oncekiBaslat),
        );

        m.host.add(
          const HostOlay(
            'baglandi',
            ad: 'Telefon',
            kontrol: true,
            dosya: true,
            oyunKolu: true,
          ),
        );
        await t.pump();
        m.host.add(
          const HostOlay(
            'dosya',
            ad: 'not.txt',
            yol: r'C:\Users\test\Downloads\AfuDesk\not.txt',
          ),
        );
        await t.pump();
        expect(find.byKey(const Key('ver_alinan_ac_0')), findsOneWidget);
        expect(find.byKey(const Key('ver_klasor_ac')), findsOneWidget);
        m.host.add(const HostOlay('uyari', metin: 'ViGEmBus gerekli'));
        await t.pump();
        expect(find.byKey(const Key('ver_kol_surucu_kur')), findsOneWidget);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'ayarlar: tema secici, duraklat, cihaz adi, gelen baglanti anahtari ve tani kopyala',
      (t) async {
        t.view.physicalSize = const Size(1000, 1400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        final pano = <String>[];
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (c) async {
            if (c.method == 'Clipboard.setData') {
              pano.add((c.arguments as Map)['text'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        final motor = SahteMotor()..arkaPlanBaslat();
        final hesap = SahteHesapServisi(
          cihazlar: [const Cihaz(id: 'ev', ad: 'Ev PC', cevrimici: true)],
        );
        addTearDown(hesap.dispose);
        await hesap.girisYap();

        await t.pumpWidget(
          MaterialApp(
            theme: afuAcikTema(),
            darkTheme: afuTema(),
            home: AyarlarSayfasi(
              servis: _SayacliGuncelleyici(),
              hesapServisi: hesap,
              motor: motor,
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.ensureVisible(find.byKey(const Key('ayarlar_tema_secici')));
        await t.tap(find.text('Açık'));
        await t.pump();
        expect(temaModuBildirici.value, ThemeMode.light);

        await t.tap(find.text('Sistem'));
        await t.pump();
        expect(temaModuBildirici.value, ThemeMode.system);

        await t.ensureVisible(find.byKey(const Key('ayarlar_duraklat')));
        await t.tap(find.byKey(const Key('ayarlar_duraklat')));
        await t.pumpAndSettle();
        expect(hesap.hesap, isNull);

        await t.ensureVisible(find.byKey(const Key('ayarlar_gelismis')));
        await t.tap(find.byKey(const Key('ayarlar_gelismis')));
        await t.pumpAndSettle();

        // Bu cihazin adini degistir
        await t.tap(find.byKey(const Key('ayarlar_cihaz_adi_degistir')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('ayarlar_cihaz_adi_girdi')),
          'Ev Dizüstü',
        );
        await t.tap(find.byKey(const Key('ayarlar_cihaz_adi_kaydet')));
        await t.pumpAndSettle();
        expect(motor.cihazAdi(), 'Ev Dizüstü');

        // Gelen baglantilara hazir ol anahtari (rust.hostDurdur)
        await t.tap(find.byKey(const Key('ayarlar_gelen_baglanti')));
        await t.pumpAndSettle();
        expect(motor.arkaPlanAcik, isFalse);
        expect(motor.cagrilar, contains('arkaPlanDurdur'));

        // Sorun giderme bilgisini kopyala (uygulama + cekirdek surumu)
        await t.tap(find.byKey(const Key('ayarlar_tani_kopyala')));
        await t.pump();
        expect(pano, hasLength(1));
        expect(pano.single, contains('1.10.23+37'));
        expect(pano.single, contains('Çekirdek: 1.10.23'));
      },
    );

    testWidgets(
      'oturum: goruntu yenile, kopmada yeniden baglan dugmeleri ve masaustu gorsel',
      (t) async {
        t.view.physicalSize = const Size(1200, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        final m = SahteMotor();
        await t.pumpWidget(
          MaterialApp(
            theme: afuTema(),
            home: OturumSayfasi(motor: m, kod: 'AFU2.x', parola: '123456'),
          ),
        );
        m.izleyici.add(IzleyiciOlay('kabul', kontrol: true, dosya: true));
        await t.pump();
        expect(find.byKey(const Key('oturum_gorsel_gonder')), findsOneWidget);
        expect(find.byKey(const Key('oturum_goruntu_yenile')), findsOneWidget);

        await t.tap(find.byKey(const Key('oturum_goruntu_yenile')));
        await t.pump();
        expect(m.cagrilar, contains('izleyiciCanlandir'));

        // Yeniden baglanirken aninda yeniden baglan dugmesi cikar
        m.izleyici.add(IzleyiciOlay('yeniden', metin: 'Yeniden bağlanılıyor…'));
        await t.pump();
        expect(find.byKey(const Key('oturum_simdi_baglan')), findsOneWidget);
        await t.tap(find.byKey(const Key('oturum_simdi_baglan')));
        expect(m.cagrilar, contains('izleyiciYenidenBaglan'));

        // Gecici kopmada Yeniden baglan dugmesi akisi tekrar baslatir
        m.izleyici.add(IzleyiciOlay('koptu', metin: 'Bağlantı kapandı.'));
        await t.pump();
        expect(find.byKey(const Key('oturum_tekrar_baglan')), findsOneWidget);
        await t.tap(find.byKey(const Key('oturum_tekrar_baglan')));
        await t.pump();
        expect(m.cagrilar.where((c) => c == 'baglan').length, 2);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('Onay kartı sistemin hareket tercihini canlı uygular', (t) async {
      final m = SahteMotor();
      await t.pumpWidget(MaterialApp(theme: afuTema(), home: OturumSayfasi(motor: m)));
      await t.pump(const Duration(milliseconds: 300));
      m.izleyici.add(IzleyiciOlay('bekliyor', ad: 'AFU'));
      await t.pump();
      final kart = find.byType(OturumKartGirisi);
      final gecis = find.descendant(of: kart, matching: find.byType(Opacity)).first;
      final halka = find.descendant(of: find.byType(AltinHalka), matching: find.byType(ScaleTransition));
      final ilk = t.widget<Opacity>(gecis).opacity;
      expect(ilk, lessThan(1));
      final boyut = t.widget<ScaleTransition>(halka).scale.value;
      await t.pump(const Duration(milliseconds: 240));
      expect(t.widget<Opacity>(gecis).opacity, 1);
      expect(t.widget<ScaleTransition>(halka).scale.value, greaterThan(boyut));

      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pump();
      expect(halka, findsNothing);
      expect(find.descendant(of: kart, matching: find.byType(TweenAnimationBuilder<double>)), findsNothing);
      expect(find.byType(AltinHalka), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('oturum: Baglantiyi kes dugmesi cam zeminli ve altin vurgulu', (
      t,
    ) async {
      t.view.physicalSize = const Size(1200, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final m = SahteMotor();
      await t.pumpWidget(
        MaterialApp(
          theme: afuTema(),
          home: OturumSayfasi(motor: m, kod: 'AFU2.x', parola: '123456'),
        ),
      );
      m.izleyici.add(IzleyiciOlay('kabul', kontrol: true));
      await t.pump();
      final kes = find.byKey(const Key('oturum_kes'));
      expect(kes, findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      final btn = t.widget<OutlinedButton>(kes);
      final cam = GloryCamTemasi.of(t.element(kes));
      expect(btn.style!.backgroundColor!.resolve({}), cam.katman1);
      expect(btn.style!.foregroundColor!.resolve({}), cam.vurguMetin);
      expect(btn.style!.side!.resolve({})!.color, cam.parlakKenar);
      expect(t.getSize(kes).height, greaterThanOrEqualTo(48));
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'bulaniksiz yuzen cam BackdropFilter kullanmaz, varsayilan kullanir',
      (t) async {
        Widget sar(bool bulaniksiz) => MaterialApp(
          theme: afuTema(),
          home: Scaffold(
            body: CamKatman.yuzen(
              bulaniksiz: bulaniksiz,
              child: const Text('x'),
            ),
          ),
        );
        await t.pumpWidget(sar(true));
        expect(find.byType(BackdropFilter), findsNothing);
        await t.pumpWidget(sar(false));
        expect(find.byType(BackdropFilter), findsOneWidget);
      },
    );
  });
}
