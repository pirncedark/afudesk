import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Windows'ta ayrı DWM başlığı yok; küçült / büyüt / kapat ve sürükleme
/// uygulamanın kendi üst bandından yapılır (native taraf: afudesk/pencere).
class PencereKontrol {
  PencereKontrol._();

  static const _kanal = MethodChannel('afudesk/pencere');

  /// Testlerde Platform kontrolünü değiştirmek için. Varsayılan: yalnız
  /// gerçek Windows uygulaması (flutter test altında kapalı).
  static bool Function() etkinMi = () =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  static bool get etkin => etkinMi();

  static final ValueNotifier<bool> buyuk = ValueNotifier<bool>(false);
  static bool _dinleniyor = false;

  static void baslat() {
    if (_dinleniyor) return;
    _dinleniyor = true;
    _kanal.setMethodCallHandler((c) async {
      if (c.method == 'durum') buyuk.value = c.arguments == true;
      return null;
    });
    _kanal.invokeMethod<bool>('durum').then((v) {
      buyuk.value = v == true;
    }).catchError((Object _) {});
  }

  static Future<void> _cagir(String yontem) async {
    try {
      await _kanal.invokeMethod<void>(yontem);
    } on PlatformException {
      // Pencere işlemi başarısızsa sessiz kal.
    } on MissingPluginException {
      // Native taraf yok (test / başka platform).
    }
  }

  static Future<void> kucult() => _cagir('kucult');
  static Future<void> buyutGeriAl() => _cagir('buyut');
  static Future<void> kapat() => _cagir('kapat');
  static Future<void> surukle() => _cagir('surukle');
}

/// Bant boşluğunu pencere sürükleme alanına çevirir; çift tık büyütür.
class PencereSurukle extends StatelessWidget {
  final Widget child;
  const PencereSurukle({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!PencereKontrol.etkin) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => PencereKontrol.surukle(),
      onDoubleTap: PencereKontrol.buyutGeriAl,
      child: child,
    );
  }
}

/// Küçült / büyüt-geri al / kapat. Yalnız Windows'ta çizilir.
class PencereDugmeleri extends StatefulWidget {
  final double yukseklik;
  const PencereDugmeleri({super.key, this.yukseklik = kToolbarHeight});

  @override
  State<PencereDugmeleri> createState() => _PencereDugmeleriState();
}

class _PencereDugmeleriState extends State<PencereDugmeleri> {
  @override
  void initState() {
    super.initState();
    if (PencereKontrol.etkin) PencereKontrol.baslat();
  }

  @override
  Widget build(BuildContext context) {
    if (!PencereKontrol.etkin) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: PencereKontrol.buyuk,
      builder: (context, buyuk, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dugme(
            anahtar: const Key('pencere_kucult'),
            ipucu: 'Küçült',
            simge: Icons.remove,
            yukseklik: widget.yukseklik,
            basildi: PencereKontrol.kucult,
          ),
          _Dugme(
            anahtar: const Key('pencere_buyut'),
            ipucu: buyuk ? 'Geri al' : 'Büyüt',
            simge: buyuk ? Icons.filter_none : Icons.crop_square,
            simgeBoyut: buyuk ? 14 : 16,
            yukseklik: widget.yukseklik,
            basildi: PencereKontrol.buyutGeriAl,
          ),
          _Dugme(
            anahtar: const Key('pencere_kapat'),
            ipucu: 'Kapat',
            simge: Icons.close,
            yukseklik: widget.yukseklik,
            kapat: true,
            basildi: PencereKontrol.kapat,
          ),
        ],
      ),
    );
  }
}

class _Dugme extends StatefulWidget {
  final Key anahtar;
  final String ipucu;
  final IconData simge;
  final double simgeBoyut;
  final double yukseklik;
  final bool kapat;
  final VoidCallback basildi;

  const _Dugme({
    required this.anahtar,
    required this.ipucu,
    required this.simge,
    required this.yukseklik,
    required this.basildi,
    this.simgeBoyut = 16,
    this.kapat = false,
  });

  @override
  State<_Dugme> createState() => _DugmeState();
}

class _DugmeState extends State<_Dugme> {
  bool _uzerinde = false;

  @override
  Widget build(BuildContext context) {
    final yazi = Theme.of(context).colorScheme.onSurface;
    final zemin = _uzerinde
        ? (widget.kapat
              ? const Color(0xFFC42B1C)
              : yazi.withValues(alpha: 0.10))
        : Colors.transparent;
    return Tooltip(
      message: widget.ipucu,
      child: MouseRegion(
        onEnter: (_) => setState(() => _uzerinde = true),
        onExit: (_) => setState(() => _uzerinde = false),
        child: GestureDetector(
          key: widget.anahtar,
          behavior: HitTestBehavior.opaque,
          onTap: widget.basildi,
          child: Container(
            width: 46,
            height: widget.yukseklik,
            color: zemin,
            alignment: Alignment.center,
            child: Icon(
              widget.simge,
              size: widget.simgeBoyut,
              color: _uzerinde && widget.kapat ? Colors.white : yazi,
            ),
          ),
        ),
      ),
    );
  }
}
