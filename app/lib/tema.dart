import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'guncelleme.dart';
import 'pencere.dart';

/// AfuDesk Glory Glass renk paleti: derin siyah zemin, #FFC800 altın sarı vurgu.
class Renk {
  static const zemin = Color(0xFF08080A);
  static const acikZemin = Color(0xFFF6F4EE);
  static const yuzey = Color(0x1FFFFFFF); // cam katmanı
  static const yuzey2 = Color(0x2BFFFFFF); // ikincil cam
  static const cubuk = Color(0xDE121215); // ekran üstü buzlu cam çubuk
  static const cizgi = Color(0x52FFC800); // parlak sarı cam kenarı
  static const vurgu = Color(0xFFFFC800);
  static const vurguAcik = Color(0xFFFFE066);
  static const vurguKoyu = Color(0xFF8C6500);
  static const vurguUstu = Color(0xFF0A0A0A); // sarı üstündeki koyu yazı
  static const basari = Color(0xFF46C98B);
  static const tehlike = Color(0xFFFF6B6B);
  static const soluk = Color(0xFFB8B2A0);
}

/// Etkin tema modu tercihi (varsayılan koyu Glory Glass; açık+koyu+sistem destekli).
final ValueNotifier<ThemeMode> temaModuBildirici = ValueNotifier<ThemeMode>(
  ThemeMode.dark,
);

String _temaKodu(ThemeMode mod) => switch (mod) {
  ThemeMode.light => 'acik',
  ThemeMode.system => 'sistem',
  ThemeMode.dark => 'koyu',
};

ThemeMode _temaModuCoz(String? deger) => switch (deger) {
  'acik' => ThemeMode.light,
  'sistem' => ThemeMode.system,
  _ => ThemeMode.dark,
};

/// Kaydedilmiş tema tercihini okur.
Future<void> temaModuYukle() async {
  try {
    final kayit = await yerelAyarOku('temaModu');
    if (kayit != null) {
      temaModuBildirici.value = _temaModuCoz(kayit);
    }
  } catch (_) {
    // Test veya kanal erişilemeyen ortamlarda varsayılan koyu tema korunur.
  }
}

/// Tema modunu günceller ve kalıcı yerel ayara yazar.
Future<void> temaModuAyarla(ThemeMode mod) async {
  temaModuBildirici.value = mod;
  try {
    await yerelAyarYaz('temaModu', _temaKodu(mod));
  } catch (_) {
    // Kaydedilemese de oturum içi görünüm güncellenir.
  }
}

/// Sistem "Hareketi Azalt" (Reduce Motion) erişilebilirlik tercihi etkin mi?
bool hareketAzaltMi(BuildContext context) {
  final media = MediaQuery.maybeDisableAnimationsOf(context);
  if (media != null) return media;
  return View.maybeOf(context)
          ?.platformDispatcher
          .accessibilityFeatures
          .disableAnimations ??
      false;
}

/// Reduce Motion açıkken animasyonları devre dışı bırakan yardımcı stil.
AnimationStyle? gloryAnimasyonStili(BuildContext context) =>
    hareketAzaltMi(context) ? AnimationStyle.noAnimation : null;

/// Liquid Glass derinlik katmanı:
/// [arka] = Katman 1 (kart, panel, sheet, AppBar)
/// [yuzen] = Katman 2 (düğme, hap çubuk, çip, uzak ekran üstü araç çubuğu)
enum CamSeviye { arka, yuzen }

/// İki katmanlı Apple Liquid Glass (sarı-siyah) tema verisi.
class GloryCamTemasi extends ThemeExtension<GloryCamTemasi> {
  final Color zemin;
  final Color ustIsik;
  final Color altIsik;
  final Color katman1;
  final Color yuzenKatman;
  final Color katman2Ust;
  final Color katman2Alt;
  final Color parlakKenar;
  final Color sonukKenar;
  final Color yuzenParlakKenar;
  final Color yuzenSonukKenar;
  final Color icIsik;
  final Color cubukCam;
  final Color girdiZemin;
  final Color ikincilMetin;
  final Color vurguMetin;
  final Color golgeRenk;
  final Color vurguGolgeRenk;
  final double bulaniklik;
  final double yuzenBulaniklik;

  const GloryCamTemasi({
    required this.zemin,
    required this.ustIsik,
    required this.altIsik,
    required this.katman1,
    required this.yuzenKatman,
    required this.katman2Ust,
    required this.katman2Alt,
    required this.parlakKenar,
    required this.sonukKenar,
    required this.yuzenParlakKenar,
    required this.yuzenSonukKenar,
    required this.icIsik,
    required this.cubukCam,
    required this.girdiZemin,
    required this.ikincilMetin,
    required this.vurguMetin,
    required this.golgeRenk,
    required this.vurguGolgeRenk,
    this.bulaniklik = 24.0,
    this.yuzenBulaniklik = 28.0,
  });

  static const koyu = GloryCamTemasi(
    zemin: Renk.zemin,
    ustIsik: Color(0x2EFFC800),
    altIsik: Color(0x12FFC800),
    katman1: Color(0x96121216),
    yuzenKatman: Color(0xB817171D),
    katman2Ust: Color(0x26FFE680),
    katman2Alt: Color(0x05FFFFFF),
    parlakKenar: Color(0x94FFE270),
    sonukKenar: Color(0x16FFC800),
    yuzenParlakKenar: Color(0xDEFFE885),
    yuzenSonukKenar: Color(0x33FFC800),
    icIsik: Color(0xA6FFF3BA),
    cubukCam: Color(0xD9111115),
    girdiZemin: Color(0x24FFFFFF),
    ikincilMetin: Color(0xFFB8B2A0),
    vurguMetin: Renk.vurgu,
    golgeRenk: Color(0x70000000),
    vurguGolgeRenk: Color(0x22FFC800),
    bulaniklik: 24.0,
    yuzenBulaniklik: 28.0,
  );

  static const acik = GloryCamTemasi(
    zemin: Renk.acikZemin,
    ustIsik: Color(0x38FFC800),
    altIsik: Color(0x18FFC800),
    katman1: Color(0xCCFFFFFF),
    yuzenKatman: Color(0xE0FFFFFF),
    katman2Ust: Color(0x38FFE680),
    katman2Alt: Color(0x12FFC800),
    parlakKenar: Color(0x99D4A200),
    sonukKenar: Color(0x24D4A200),
    yuzenParlakKenar: Color(0xCCD4A200),
    yuzenSonukKenar: Color(0x40D4A200),
    icIsik: Color(0xF0FFFFFF),
    cubukCam: Color(0xE6FAF7EE),
    girdiZemin: Color(0x12000000),
    ikincilMetin: Color(0xFF5D5748),
    vurguMetin: Renk.vurguKoyu,
    golgeRenk: Color(0x24000000),
    vurguGolgeRenk: Color(0x24FFC800),
    bulaniklik: 24.0,
    yuzenBulaniklik: 28.0,
  );

  static GloryCamTemasi of(BuildContext context) {
    final tema = Theme.of(context);
    return tema.extension<GloryCamTemasi>() ??
        (tema.brightness == Brightness.light ? acik : koyu);
  }

  @override
  GloryCamTemasi copyWith({
    Color? zemin,
    Color? ustIsik,
    Color? altIsik,
    Color? katman1,
    Color? yuzenKatman,
    Color? katman2Ust,
    Color? katman2Alt,
    Color? parlakKenar,
    Color? sonukKenar,
    Color? yuzenParlakKenar,
    Color? yuzenSonukKenar,
    Color? icIsik,
    Color? cubukCam,
    Color? girdiZemin,
    Color? ikincilMetin,
    Color? vurguMetin,
    Color? golgeRenk,
    Color? vurguGolgeRenk,
    double? bulaniklik,
    double? yuzenBulaniklik,
  }) => GloryCamTemasi(
    zemin: zemin ?? this.zemin,
    ustIsik: ustIsik ?? this.ustIsik,
    altIsik: altIsik ?? this.altIsik,
    katman1: katman1 ?? this.katman1,
    yuzenKatman: yuzenKatman ?? this.yuzenKatman,
    katman2Ust: katman2Ust ?? this.katman2Ust,
    katman2Alt: katman2Alt ?? this.katman2Alt,
    parlakKenar: parlakKenar ?? this.parlakKenar,
    sonukKenar: sonukKenar ?? this.sonukKenar,
    yuzenParlakKenar: yuzenParlakKenar ?? this.yuzenParlakKenar,
    yuzenSonukKenar: yuzenSonukKenar ?? this.yuzenSonukKenar,
    icIsik: icIsik ?? this.icIsik,
    cubukCam: cubukCam ?? this.cubukCam,
    girdiZemin: girdiZemin ?? this.girdiZemin,
    ikincilMetin: ikincilMetin ?? this.ikincilMetin,
    vurguMetin: vurguMetin ?? this.vurguMetin,
    golgeRenk: golgeRenk ?? this.golgeRenk,
    vurguGolgeRenk: vurguGolgeRenk ?? this.vurguGolgeRenk,
    bulaniklik: bulaniklik ?? this.bulaniklik,
    yuzenBulaniklik: yuzenBulaniklik ?? this.yuzenBulaniklik,
  );

  @override
  GloryCamTemasi lerp(ThemeExtension<GloryCamTemasi>? other, double t) {
    if (other is! GloryCamTemasi) return this;
    return GloryCamTemasi(
      zemin: Color.lerp(zemin, other.zemin, t)!,
      ustIsik: Color.lerp(ustIsik, other.ustIsik, t)!,
      altIsik: Color.lerp(altIsik, other.altIsik, t)!,
      katman1: Color.lerp(katman1, other.katman1, t)!,
      yuzenKatman: Color.lerp(yuzenKatman, other.yuzenKatman, t)!,
      katman2Ust: Color.lerp(katman2Ust, other.katman2Ust, t)!,
      katman2Alt: Color.lerp(katman2Alt, other.katman2Alt, t)!,
      parlakKenar: Color.lerp(parlakKenar, other.parlakKenar, t)!,
      sonukKenar: Color.lerp(sonukKenar, other.sonukKenar, t)!,
      yuzenParlakKenar: Color.lerp(
        yuzenParlakKenar,
        other.yuzenParlakKenar,
        t,
      )!,
      yuzenSonukKenar: Color.lerp(yuzenSonukKenar, other.yuzenSonukKenar, t)!,
      icIsik: Color.lerp(icIsik, other.icIsik, t)!,
      cubukCam: Color.lerp(cubukCam, other.cubukCam, t)!,
      girdiZemin: Color.lerp(girdiZemin, other.girdiZemin, t)!,
      ikincilMetin: Color.lerp(ikincilMetin, other.ikincilMetin, t)!,
      vurguMetin: Color.lerp(vurguMetin, other.vurguMetin, t)!,
      golgeRenk: Color.lerp(golgeRenk, other.golgeRenk, t)!,
      vurguGolgeRenk: Color.lerp(vurguGolgeRenk, other.vurguGolgeRenk, t)!,
      bulaniklik: ui.lerpDouble(bulaniklik, other.bulaniklik, t)!,
      yuzenBulaniklik: ui.lerpDouble(
        yuzenBulaniklik,
        other.yuzenBulaniklik,
        t,
      )!,
    );
  }
}

class _GlorySayfaGecisi extends PageTransitionsBuilder {
  const _GlorySayfaGecisi();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (hareketAzaltMi(context)) return child;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, sayfa) {
        if (animation.isCompleted || animation.value >= 0.999) {
          return sayfa!;
        }
        final opaklik = Curves.easeOutCubic.transform(
          animation.value.clamp(0.0, 1.0),
        );
        return Opacity(opacity: opaklik, child: sayfa);
      },
    );
  }
}

ThemeData _ortakTema({
  required Brightness brightness,
  required GloryCamTemasi cam,
}) {
  final acik = brightness == Brightness.light;
  final sema =
      ColorScheme.fromSeed(
        seedColor: Renk.vurgu,
        brightness: brightness,
        surface: acik ? const Color(0xFFFFFFFF) : const Color(0xFF141418),
      ).copyWith(
        primary: Renk.vurgu,
        onPrimary: Renk.vurguUstu,
        secondary: Renk.vurgu,
        onSecondary: Renk.vurguUstu,
        primaryContainer: acik
            ? const Color(0xFFFFECB3)
            : const Color(0x3DFFC800),
        onPrimaryContainer: acik ? Renk.vurguUstu : Renk.vurguAcik,
        surfaceContainerHighest: cam.girdiZemin,
        onSurfaceVariant: cam.ikincilMetin,
        error: Renk.tehlike,
      );

  const gecisler = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: _GlorySayfaGecisi(),
      TargetPlatform.iOS: _GlorySayfaGecisi(),
      TargetPlatform.windows: _GlorySayfaGecisi(),
      TargetPlatform.linux: _GlorySayfaGecisi(),
      TargetPlatform.macOS: _GlorySayfaGecisi(),
    },
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: sema,
    scaffoldBackgroundColor: cam.zemin,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    pageTransitionsTheme: gecisler,
    extensions: [cam],
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: acik ? const Color(0xFF14120C) : Colors.white,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: cam.katman1,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: cam.parlakKenar),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: acik ? const Color(0xF5FFFFFF) : const Color(0xF2141418),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: cam.parlakKenar),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: acik ? const Color(0xF21C1A14) : const Color(0xF21E1E24),
      contentTextStyle: const TextStyle(color: Colors.white),
      actionTextColor: Renk.vurgu,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0x52FFC800)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cam.girdiZemin,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: cam.parlakKenar.withValues(alpha: 0.45)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: cam.parlakKenar.withValues(alpha: 0.45)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Renk.vurgu, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Renk.vurgu,
        foregroundColor: Renk.vurguUstu,
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: cam.vurguMetin,
        side: BorderSide(color: cam.yuzenParlakKenar.withValues(alpha: 0.7)),
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: cam.vurguMetin,
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        tapTargetSize: MaterialTapTargetSize.padded,
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Renk.vurgu : cam.katman1,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? Renk.vurguUstu
              : (acik ? const Color(0xFF14120C) : Colors.white),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: cam.parlakKenar)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: cam.yuzenKatman,
      side: BorderSide(color: cam.yuzenParlakKenar.withValues(alpha: 0.7)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Renk.vurgu),
    switchTheme: SwitchThemeData(
      materialTapTargetSize: MaterialTapTargetSize.padded,
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Renk.vurguUstu : null,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Renk.vurgu : null,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      materialTapTargetSize: MaterialTapTargetSize.padded,
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Renk.vurgu : null,
      ),
      checkColor: const WidgetStatePropertyAll(Renk.vurguUstu),
    ),
  );
}

/// Koyu Glory Glass teması (varsayılan: siyah zemin + #FFC800 vurgu).
ThemeData afuTema() =>
    _ortakTema(brightness: Brightness.dark, cam: GloryCamTemasi.koyu);

/// Açık Glory Glass teması (Apple HIG uyumlu yüksek kontrast + #FFC800 cam vurgu).
ThemeData afuAcikTema() =>
    _ortakTema(brightness: Brightness.light, cam: GloryCamTemasi.acik);

final Map<double, ui.ImageFilter> _bulaniklikOnbellek = {};
ui.ImageFilter _bulaniklikFiltresi(double sigma) =>
    _bulaniklikOnbellek.putIfAbsent(
      sigma,
      () => ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
    );

final Map<Object, ui.Shader> _shaderOnbellek = {};
ui.Shader _shaderAl(Object anahtar, ui.Shader Function() uret) {
  final mevcut = _shaderOnbellek[anahtar];
  if (mevcut != null) return mevcut;
  if (_shaderOnbellek.length >= 96) {
    _shaderOnbellek.remove(_shaderOnbellek.keys.first);
  }
  return _shaderOnbellek[anahtar] = uret();
}

/// Katman 0: Siyah zemin + hafif sarı radyal ışık ambiyansı.
class GloryZemin extends StatelessWidget {
  final Widget child;
  const GloryZemin({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final cam = GloryCamTemasi.of(context);
    return CustomPaint(
      painter: _ZeminRessami(
        zemin: cam.zemin,
        ustIsik: cam.ustIsik,
        altIsik: cam.altIsik,
      ),
      child: child,
    );
  }
}

class _ZeminRessami extends CustomPainter {
  final Color zemin;
  final Color ustIsik;
  final Color altIsik;

  const _ZeminRessami({
    required this.zemin,
    required this.ustIsik,
    required this.altIsik,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final tam = Offset.zero & size;
    canvas.drawRect(tam, Paint()..color = zemin);
    final yaricap = size.longestSide * 0.82;
    if (yaricap <= 1) return;
    final merkez = Offset(size.width * 0.5, size.height * 0.04);
    final shader = _shaderAl(
      (
        'zemin',
        size.width.round(),
        size.height.round(),
        zemin,
        ustIsik,
        altIsik,
      ),
      () => ui.Gradient.radial(
        merkez,
        yaricap,
        [ustIsik, altIsik, zemin],
        const [0.0, 0.42, 1.0],
      ),
    );
    canvas.drawRect(tam, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_ZeminRessami old) =>
      old.zemin != zemin || old.ustIsik != ustIsik || old.altIsik != altIsik;
}

/// Ortak iki katmanlı Apple Liquid Glass bileşeni:
/// - [CamSeviye.arka] (Katman 1: kart, panel, sheet, AppBar): yüksek sigma BackdropFilter,
///   koyu tint, üst-sol parlak alt-sağ sönük gradyan kenar, iç üst parlama.
/// - [CamSeviye.yuzen] (Katman 2: düğme, hap çubuk, çip, uzak ekran üstü araç çubuğu):
///   daha belirgin parlak gradyan kenar + yumuşak derinlik gölgesi.
class CamKatman extends StatelessWidget {
  final Widget child;
  final CamSeviye seviye;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final double yaricap;
  final bool daire;
  final bool kenarCubugu;
  final bool ustKenar;
  final bool altKenar;
  final bool secili;
  final VoidCallback? onTap;
  final Key? dokunmaAnahtari;
  final Color? vurguKenar;
  final double? genislik;
  final double? yukseklik;

  /// Canlı uzak görüntü üstünde: arka plan bulanıklığı yok, sabit yarı saydam cam dolgu (performans).
  final bool bulaniksiz;

  const CamKatman({
    super.key,
    required this.child,
    this.seviye = CamSeviye.arka,
    this.margin,
    this.padding,
    this.yaricap = 18,
    this.daire = false,
    this.kenarCubugu = false,
    this.ustKenar = false,
    this.altKenar = false,
    this.secili = false,
    this.onTap,
    this.dokunmaAnahtari,
    this.vurguKenar,
    this.genislik,
    this.yukseklik,
    this.bulaniksiz = false,
  });

  /// Katman 1: Arka cam (kart, panel, alt sayfa/sheet, AppBar).
  const CamKatman.arka({
    super.key,
    required this.child,
    this.margin,
    this.padding,
    this.yaricap = 18,
    this.kenarCubugu = false,
    this.ustKenar = false,
    this.altKenar = false,
    this.secili = false,
    this.onTap,
    this.dokunmaAnahtari,
    this.vurguKenar,
    this.genislik,
    this.yukseklik,
  }) : bulaniksiz = false,
       seviye = CamSeviye.arka,
       daire = false;

  /// Katman 2: Yüzen cam (düğme, hap çubuk, çip, uzak ekran üstü araç çubuğu).
  const CamKatman.yuzen({
    super.key,
    required this.child,
    this.margin,
    this.padding,
    this.yaricap = 999,
    this.daire = false,
    this.kenarCubugu = false,
    this.ustKenar = false,
    this.altKenar = false,
    this.secili = false,
    this.onTap,
    this.dokunmaAnahtari,
    this.vurguKenar,
    this.genislik,
    this.yukseklik,
    this.bulaniksiz = false,
  }) : seviye = CamSeviye.yuzen;

  @override
  Widget build(BuildContext context) {
    final cam = GloryCamTemasi.of(context);
    final azalt = hareketAzaltMi(context);
    final yuzen = seviye == CamSeviye.yuzen;
    final sigma = yuzen ? cam.yuzenBulaniklik : cam.bulaniklik;
    final ustSolKenar =
        vurguKenar ??
        (secili
            ? Renk.vurguAcik
            : (yuzen ? cam.yuzenParlakKenar : cam.parlakKenar));
    final altSagKenar = secili
        ? Renk.vurgu.withValues(alpha: 0.65)
        : (yuzen ? cam.yuzenSonukKenar : cam.sonukKenar);
    final tabanTint = secili
        ? Renk.vurgu.withValues(alpha: 0.30)
        : (kenarCubugu
              ? cam.cubukCam
              : (yuzen ? cam.yuzenKatman : cam.katman1));
    final ustParlama = secili
        ? const Color(0xE6FFF8D6)
        : (yuzen ? cam.icIsik : cam.icIsik.withValues(alpha: 0.8));

    Widget govde = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    if (genislik != null || yukseklik != null) {
      govde = SizedBox(width: genislik, height: yukseklik, child: govde);
    }

    final etkilesimli = onTap != null || dokunmaAnahtari != null;
    if (etkilesimli) {
      govde = ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: InkWell(
          key: dokunmaAnahtari,
          customBorder: daire
              ? const CircleBorder()
              : (kenarCubugu
                    ? null
                    : RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(yaricap),
                      )),
          splashFactory: azalt ? NoSplash.splashFactory : null,
          highlightColor: azalt ? Colors.transparent : null,
          onTap: onTap,
          child: govde,
        ),
      );
    }

    final icUstRenk = secili
        ? Renk.vurguAcik.withValues(alpha: 0.34)
        : (yuzen ? cam.katman2Ust.withValues(alpha: 0.24) : cam.katman2Ust);

    final cizim = CustomPaint(
      painter: _CamArkaRessami(
        tabanRenk: tabanTint,
        ustSolIsik: icUstRenk,
        altSagIsik: cam.katman2Alt,
        yaricap: yaricap,
        daire: daire,
        kenarCubugu: kenarCubugu,
      ),
      foregroundPainter: _CamKenarRessami(
        ustSolRenk: ustSolKenar,
        altSagRenk: altSagKenar,
        icIsikRenk: ustParlama,
        yaricap: yaricap,
        kalinlik: yuzen ? 1.45 : 1.15,
        daire: daire,
        kenarCubugu: kenarCubugu,
        ustKenar: ustKenar,
        altKenar: altKenar,
      ),
      child: Material(type: MaterialType.transparency, child: govde),
    );
    final Widget icerik = bulaniksiz
        ? cizim
        : BackdropFilter(filter: _bulaniklikFiltresi(sigma), child: cizim);

    Widget sarili = daire
        ? ClipOval(child: icerik)
        : (kenarCubugu
              ? ClipRect(child: icerik)
              : ClipRRect(
                  borderRadius: BorderRadius.circular(yaricap),
                  child: icerik,
                ));

    if (yuzen) {
      sarili = DecoratedBox(
        decoration: BoxDecoration(
          shape: daire ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: daire || kenarCubugu
              ? null
              : BorderRadius.circular(yaricap),
          boxShadow: [
            BoxShadow(
              color: cam.golgeRenk,
              blurRadius: kenarCubugu ? 16 : 20,
              offset: Offset(0, kenarCubugu ? 4 : 8),
            ),
            BoxShadow(
              color: secili
                  ? Renk.vurgu.withValues(alpha: 0.32)
                  : cam.vurguGolgeRenk,
              blurRadius: 12,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: sarili,
      );
    }

    if (margin == null) return sarili;
    return Padding(padding: margin!, child: sarili);
  }
}

/// Tüm ekranların üstünde Katman 1 (veya uzak ekran üstünde Katman 2) buzlu cam AppBar.
class GloryCamAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool yuzen;
  final double? toolbarHeight;

  const GloryCamAppBar({
    super.key,
    this.title,
    this.actions,
    this.leading,
    this.yuzen = false,
    this.toolbarHeight,
  });

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight ?? kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final pencere = PencereKontrol.etkin;
    final yukseklik = toolbarHeight ?? kToolbarHeight;
    return AppBar(
      toolbarHeight: toolbarHeight,
      leading: leading,
      title: title,
      // Windows'ta ayrı başlık yok: bu bant sürükleme alanı + pencere düğmeleri.
      actions: pencere
          ? [...?actions, PencereDugmeleri(yukseklik: yukseklik)]
          : actions,
      actionsPadding: pencere ? EdgeInsets.zero : null,
      backgroundColor: Colors.transparent,
      flexibleSpace: PencereSurukle(
        child: CamKatman(
          seviye: yuzen ? CamSeviye.yuzen : CamSeviye.arka,
          kenarCubugu: true,
          altKenar: true,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// Katman 1 arka cam kartı (ortak [CamKatman] üstüne kurulu).
class GloryCamKart extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final double yaricap;
  final VoidCallback? onTap;
  final Key? dokunmaAnahtari;
  final Color? vurguKenar;
  final CamSeviye seviye;

  const GloryCamKart({
    super.key,
    required this.child,
    this.margin,
    this.padding,
    this.yaricap = 18,
    this.onTap,
    this.dokunmaAnahtari,
    this.vurguKenar,
    this.seviye = CamSeviye.arka,
  });

  @override
  Widget build(BuildContext context) {
    return CamKatman(
      seviye: seviye,
      margin: margin,
      padding: padding,
      yaricap: yaricap,
      onTap: onTap,
      dokunmaAnahtari: dokunmaAnahtari,
      vurguKenar: vurguKenar,
      child: child,
    );
  }
}

/// Ekran üstü ve altı için iki katmanlı buzlu Liquid Glass çubuk (ortak [CamKatman] üstüne kurulu).
class GloryCamCubuk extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool ustKenar;
  final bool altKenar;
  final CamSeviye seviye;

  const GloryCamCubuk({
    super.key,
    required this.child,
    this.padding,
    this.ustKenar = false,
    this.altKenar = false,
    this.seviye = CamSeviye.yuzen,
  });

  @override
  Widget build(BuildContext context) {
    return CamKatman(
      seviye: seviye,
      kenarCubugu: true,
      ustKenar: ustKenar,
      altKenar: altKenar,
      padding: padding,
      child: child,
    );
  }
}

class _CamArkaRessami extends CustomPainter {
  final Color tabanRenk;
  final Color ustSolIsik;
  final Color altSagIsik;
  final double yaricap;
  final bool daire;
  final bool kenarCubugu;

  const _CamArkaRessami({
    required this.tabanRenk,
    required this.ustSolIsik,
    required this.altSagIsik,
    required this.yaricap,
    required this.daire,
    required this.kenarCubugu,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final alan = Offset.zero & size;
    final ustRenk = Color.alphaBlend(ustSolIsik, tabanRenk);
    final altRenk = Color.alphaBlend(altSagIsik, tabanRenk);
    final shader = _shaderAl(
      ('arka', size.width.round(), size.height.round(), ustRenk, altRenk),
      () => ui.Gradient.linear(Offset.zero, Offset(size.width, size.height), [
        ustRenk,
        altRenk,
      ]),
    );
    final boya = Paint()..shader = shader;
    if (daire) {
      canvas.drawCircle(alan.center, alan.shortestSide / 2, boya);
    } else if (kenarCubugu) {
      canvas.drawRect(alan, boya);
    } else {
      final r = yaricap.clamp(0.0, alan.shortestSide / 2);
      canvas.drawRRect(RRect.fromRectAndRadius(alan, Radius.circular(r)), boya);
    }
  }

  @override
  bool shouldRepaint(_CamArkaRessami old) =>
      old.tabanRenk != tabanRenk ||
      old.ustSolIsik != ustSolIsik ||
      old.altSagIsik != altSagIsik ||
      old.yaricap != yaricap ||
      old.daire != daire ||
      old.kenarCubugu != kenarCubugu;
}

class _CamKenarRessami extends CustomPainter {
  final Color ustSolRenk;
  final Color altSagRenk;
  final Color icIsikRenk;
  final double yaricap;
  final double kalinlik;
  final bool daire;
  final bool kenarCubugu;
  final bool ustKenar;
  final bool altKenar;

  const _CamKenarRessami({
    required this.ustSolRenk,
    required this.altSagRenk,
    required this.icIsikRenk,
    required this.yaricap,
    required this.kalinlik,
    required this.daire,
    required this.kenarCubugu,
    required this.ustKenar,
    required this.altKenar,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 || size.height <= 2) return;
    final w = size.width.round();
    final h = size.height.round();

    if (kenarCubugu) {
      final kenarShader = _shaderAl(
        ('cubukKenar', w, ustSolRenk, altSagRenk),
        () => ui.Gradient.linear(
          Offset.zero,
          Offset(size.width, 0),
          [ustSolRenk, ustSolRenk.withValues(alpha: 0.65), altSagRenk],
          const [0.0, 0.5, 1.0],
        ),
      );
      final kenarBoya = Paint()
        ..strokeWidth = kalinlik
        ..shader = kenarShader;
      if (ustKenar) {
        canvas.drawLine(
          Offset(0, kalinlik / 2),
          Offset(size.width, kalinlik / 2),
          kenarBoya,
        );
        final parlamaShader = _shaderAl(
          ('cubukParlama', w, icIsikRenk),
          () => ui.Gradient.linear(
            const Offset(0, 1.8),
            Offset(size.width, 1.8),
            [Colors.transparent, icIsikRenk, Colors.transparent],
            const [0.05, 0.5, 0.95],
          ),
        );
        canvas.drawLine(
          const Offset(0, 1.8),
          Offset(size.width, 1.8),
          Paint()
            ..strokeWidth = 1.0
            ..shader = parlamaShader,
        );
      }
      if (altKenar) {
        final y = size.height - kalinlik / 2;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), kenarBoya);
      }
      return;
    }

    final icPay = kalinlik / 2;
    final alan = Rect.fromLTWH(
      icPay,
      icPay,
      size.width - kalinlik,
      size.height - kalinlik,
    );
    if (alan.width <= 0 || alan.height <= 0) return;

    final ortaRenk = Color.lerp(ustSolRenk, altSagRenk, 0.55)!;
    final cerceveShader = _shaderAl(
      ('kenar', w, h, ustSolRenk, altSagRenk),
      () => ui.Gradient.linear(
        Offset.zero,
        Offset(size.width, size.height),
        [ustSolRenk, ortaRenk, altSagRenk],
        const [0.0, 0.48, 1.0],
      ),
    );
    final cerceveBoya = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = kalinlik
      ..shader = cerceveShader;

    if (daire) {
      final r = alan.shortestSide / 2;
      final merkez = alan.center;
      canvas.drawCircle(merkez, r, cerceveBoya);
      if (r > 8) {
        final yayRect = Rect.fromCircle(center: merkez, radius: r - 1.2);
        final yayBoya = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..strokeCap = StrokeCap.round
          ..color = icIsikRenk.withValues(alpha: 0.75);
        canvas.drawArc(yayRect, -2.45, 1.75, false, yayBoya);
      }
      return;
    }

    final r = yaricap.clamp(0.0, alan.shortestSide / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(alan, Radius.circular(r)),
      cerceveBoya,
    );

    // İç üst speküler parlama
    if (size.width * 0.35 < 6) return;
    final sol = (r * 0.65).clamp(6.0, size.width * 0.35);
    final sag = size.width - sol;
    if (sag > sol + 4 && size.height > 6) {
      const y = 1.4;
      final parlamaShader = _shaderAl(
        ('icParlama', w, sol.round(), icIsikRenk),
        () => ui.Gradient.linear(
          Offset(sol, y),
          Offset(sag, y),
          [Colors.transparent, icIsikRenk, Colors.transparent],
          const [0.0, 0.45, 1.0],
        ),
      );
      canvas.drawLine(
        Offset(sol, y),
        Offset(sag, y),
        Paint()
          ..strokeWidth = 1.15
          ..strokeCap = StrokeCap.round
          ..shader = parlamaShader,
      );
    }
  }

  @override
  bool shouldRepaint(_CamKenarRessami oldDelegate) =>
      oldDelegate.ustSolRenk != ustSolRenk ||
      oldDelegate.altSagRenk != altSagRenk ||
      oldDelegate.icIsikRenk != icIsikRenk ||
      oldDelegate.yaricap != yaricap ||
      oldDelegate.kalinlik != kalinlik ||
      oldDelegate.daire != daire ||
      oldDelegate.kenarCubugu != kenarCubugu ||
      oldDelegate.ustKenar != ustKenar ||
      oldDelegate.altKenar != altKenar;
}

/// AfuDesk'in iki katmanlı sarı-siyah Glory Glass vektör logosu (`assets/logo.svg` ile aynı tasarım).
class AfuLogo extends StatelessWidget {
  final double boyut;
  const AfuLogo({super.key, this.boyut = 36});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'AfuDesk logosu',
      image: true,
      child: RepaintBoundary(
        child: SizedBox(
          width: boyut,
          height: boyut,
          child: const CustomPaint(painter: _AfuLogoRessami()),
        ),
      ),
    );
  }
}

class _AfuLogoRessami extends CustomPainter {
  const _AfuLogoRessami();

  static final ui.Shader _tabanShader = ui.Gradient.linear(
    const Offset(64, 32),
    const Offset(448, 480),
    const [Color(0xFF17171C), Color(0xFF0C0C0F), Color(0xFF070709)],
    const [0.0, 0.55, 1.0],
  );
  static final ui.Shader _haleShader = ui.Gradient.radial(
    const Offset(256, 195),
    276,
    const [Color(0x56FFC800), Color(0x1AFFC800), Colors.transparent],
    const [0.0, 0.55, 1.0],
  );
  static final ui.Shader _onCamShader = ui.Gradient.linear(
    const Offset(168, 168),
    const Offset(424, 404),
    const [Color(0x42FFE066), Color(0x24FFC800), Color(0xAD101014)],
    const [0.0, 0.42, 1.0],
  );
  static final ui.Shader _amblemShader = ui.Gradient.linear(
    const Offset(236, 232),
    const Offset(340, 334),
    const [Color(0xFFFFE47A), Renk.vurgu],
  );

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final scale = s / 512.0;
    canvas.save();
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);
    canvas.scale(scale);

    final disKutu = RRect.fromRectAndRadius(
      const Rect.fromLTWH(20, 20, 472, 472),
      const Radius.circular(112),
    );
    // Obsidyen taban
    canvas.drawRRect(disKutu, Paint()..shader = _tabanShader);
    // Altın hale
    canvas.drawRRect(disKutu, Paint()..shader = _haleShader);
    // Dış parlak sarı kenar
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(22, 22, 468, 468),
        const Radius.circular(110),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = const Color(0x8CFFC800),
    );

    // Katman 1: Arka buzlu cam kartı
    final arka = RRect.fromRectAndRadius(
      const Rect.fromLTWH(88, 108, 272, 212),
      const Radius.circular(34),
    );
    canvas.drawRRect(arka, Paint()..color = const Color(0x28FFFFFF));
    canvas.drawRRect(
      arka,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = const Color(0x85FFC800),
    );
    canvas.drawLine(
      const Offset(118, 118),
      const Offset(330, 118),
      Paint()
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x8CFFF2B2),
    );

    // Katman 2: Öndeki ikinci cam penceresi
    final on = RRect.fromRectAndRadius(
      const Rect.fromLTWH(152, 178, 272, 220),
      const Radius.circular(36),
    );
    canvas.drawRRect(on, Paint()..color = const Color(0xBF0B0B0E));
    canvas.drawRRect(on, Paint()..shader = _onCamShader);
    canvas.drawRRect(
      on,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xEAFFC800),
    );
    canvas.drawLine(
      const Offset(186, 190),
      const Offset(390, 190),
      Paint()
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xC7FFF6CC),
    );

    // Merkez bağlantı / kontrol A amblemi
    final yol = Path()
      ..moveTo(236, 334)
      ..lineTo(288, 232)
      ..lineTo(340, 334);
    canvas.drawPath(
      yol,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 24
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = _amblemShader,
    );
    canvas.drawLine(
      const Offset(254, 304),
      const Offset(322, 304),
      Paint()
        ..strokeWidth = 18
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFFFE98A),
    );
    canvas.drawCircle(
      const Offset(288, 232),
      14,
      Paint()..color = const Color(0xFFFFF5C0),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
