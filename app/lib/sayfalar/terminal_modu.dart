import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../pencere.dart';
import '../tema.dart';
import '../bilesenler/oturum_hareketi.dart';

/// Aynı oturumun kırpılmış karelerini gösterir; yeni bağlantı oluşturmaz.
class TerminalModu extends StatelessWidget {
  final List<Map<String, dynamic>> terminaller;
  final String? secilenTerminal;
  final ValueChanged<Map<String, dynamic>>? terminalSec;
  final VoidCallback? gorselGonder;
  final VoidCallback? gorselYapistir;
  final ValueChanged<Size>? alanOlculdu;
  final ui.Image? kare;
  final Widget yaziAlani;
  final bool ctrl;
  final bool klavyeAcik;
  final VoidCallback kapat, klavye, ctrlDegistir, kopyayiKes, ctrlP, yapistir;
  final ValueChanged<String> tus;
  final ValueChanged<bool> basKonus;
  final void Function(Offset konum, Size alan) konum;
  final ValueChanged<int> fare;
  final ValueChanged<PointerScrollEvent> kaydir;

  const TerminalModu({
    super.key,
    this.terminaller = const [],
    this.secilenTerminal,
    this.terminalSec,
    this.gorselGonder,
    this.gorselYapistir,
    this.alanOlculdu,
    required this.kare,
    required this.yaziAlani,
    required this.ctrl,
    required this.klavyeAcik,
    required this.kapat,
    required this.klavye,
    required this.ctrlDegistir,
    required this.kopyayiKes,
    required this.ctrlP,
    required this.yapistir,
    required this.tus,
    required this.basKonus,
    required this.konum,
    required this.fare,
    required this.kaydir,
  });

  @override
  Widget build(BuildContext context) {
    final cam = GloryCamTemasi.of(context);
    Widget dugme(String ad, String etiket, VoidCallback? islem) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: OutlinedButton(
        key: Key('terminal_$ad'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          backgroundColor: ad == 'ctrl' && ctrl
              ? Renk.vurgu.withValues(alpha: 0.25)
              : null,
          side: ad == 'ctrl' && ctrl
              ? const BorderSide(color: Renk.vurgu)
              : null,
        ),
        onPressed: islem,
        child: Text(etiket),
      ),
    );
    final seenIds = <String>{};
    final benzersizTerminaller = <Map<String, dynamic>>[];
    for (final t in terminaller) {
      final id = '${t['id']}';
      if (seenIds.add(id)) benzersizTerminaller.add(t);
    }
    final gecerliSecim =
        secilenTerminal != null && seenIds.contains(secilenTerminal)
        ? secilenTerminal
        : null;
    final imeAcik = MediaQuery.viewInsetsOf(context).bottom > 0;
    final sayfa = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) kapat();
      },
      child: Scaffold(
        key: Key(alanOlculdu == null ? 'terminal_modu' : 'terminal_bekliyor'),
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(
            children: [
              if (PencereKontrol.etkin)
                const Row(
                  children: [
                    Expanded(child: PencereSurukle(child: SizedBox(height: 32))),
                    PencereDugmeleri(yukseklik: 32),
                  ],
                ),
              if (MediaQuery.sizeOf(context).height >
                  MediaQuery.sizeOf(context).width)
                CamKatman.arka(
                  kenarCubugu: true,
                  altKenar: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: DropdownButton<String>(
                    key: const Key('terminal_secici'),
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    dropdownColor: cam.cubukCam,
                    value: gecerliSecim,
                    hint: const Text('Terminal seç'),
                    items: [
                      for (final t in benzersizTerminaller)
                        DropdownMenuItem(
                          value: '${t['id']}',
                          child: Text(
                            '${t['baslik'] ?? t['uygulama'] ?? 'Terminal'}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: terminalSec == null
                        ? null
                        : (id) {
                            terminalSec!(
                              benzersizTerminaller.firstWhere(
                                (t) => '${t['id']}' == id,
                              ),
                            );
                          },
                  ),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    if (!c.maxWidth.isFinite ||
                        !c.maxHeight.isFinite ||
                        c.maxWidth <= 0 ||
                        c.maxHeight <= 0) {
                      return const SizedBox.shrink();
                    }
                    final olculdu = alanOlculdu;
                    if (olculdu != null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (context.mounted) olculdu(c.biggest);
                      });
                    }
                    final k = kare;
                    if (k == null ||
                        !goruntuCanli(k) ||
                        k.width <= 0 ||
                        k.height <= 0) {
                      return const GloryZemin(
                        child: Center(child: AltinHalka()),
                      );
                    }
                    final alan = Size(
                      c.maxWidth,
                      imeAcik || klavyeAcik
                          ? math.max(
                              c.maxHeight,
                              c.maxWidth * k.height / k.width,
                            )
                          : c.maxHeight,
                    );
                    // reverse keeps the prompt visible when the software keyboard shrinks
                    // the viewport; the user can scroll back to earlier lines.
                    return SingleChildScrollView(
                      key: const Key('terminal_kaydirma'),
                      reverse: true,
                      child: Listener(
                        onPointerHover: (e) => konum(e.localPosition, alan),
                        onPointerDown: (e) {
                          konum(e.localPosition, alan);
                          if (e.kind == PointerDeviceKind.mouse) {
                            fare(e.buttons);
                          }
                        },
                        onPointerMove: (e) {
                          if (e.kind != PointerDeviceKind.mouse) return;
                          konum(e.localPosition, alan);
                          fare(e.buttons);
                        },
                        onPointerUp: (e) {
                          if (e.kind == PointerDeviceKind.mouse) {
                            fare(e.buttons);
                          }
                        },
                        onPointerCancel: (_) => fare(0),
                        onPointerSignal: (e) {
                          if (e is PointerScrollEvent) kaydir(e);
                        },
                        child: GestureDetector(
                          supportedDevices: const {
                            ui.PointerDeviceKind.touch,
                            ui.PointerDeviceKind.stylus,
                          },
                          onTapUp: (e) {
                            konum(e.localPosition, alan);
                            fare(kPrimaryMouseButton);
                            fare(0);
                          },
                          child: SizedBox(
                            width: alan.width,
                            height: alan.height,
                            child: RawImage(
                              key: const Key('terminal_kare'),
                              image: k,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              CamKatman.yuzen(
                kenarCubugu: true,
                ustKenar: true,
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Focus(
                  canRequestFocus: false,
                  descendantsAreFocusable: false,
                  child: Row(
                    children: [
                      IconButton(
                        key: const Key('terminal_geri'),
                        tooltip: 'Masaüstüne dön',
                        onPressed: kapat,
                        icon: const Icon(Icons.arrow_back),
                      ),
                      IconButton.filled(
                        key: const Key('terminal_klavye'),
                        tooltip: 'Klavye',
                        onPressed: klavye,
                        icon: Icon(
                          klavyeAcik ? Icons.keyboard_hide : Icons.keyboard,
                        ),
                      ),
                      const SizedBox(width: 4),
                      _BasKonusDugmesi(basKonus: basKonus),
                      const SizedBox(width: 4),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              dugme('esc', 'Esc', () => tus('Escape')),
                              dugme('tab', 'Tab', () => tus('Tab')),
                              dugme('ctrl', 'Ctrl', ctrlDegistir),
                              dugme('yukari', '↑', () => tus('ArrowUp')),
                              dugme('asagi', '↓', () => tus('ArrowDown')),
                              dugme('sol', '←', () => tus('ArrowLeft')),
                              dugme('sag', '→', () => tus('ArrowRight')),
                              dugme('enter', 'Enter', () => tus('Enter')),
                              dugme('ctrl_c', 'Ctrl+C', kopyayiKes),
                              dugme('ctrl_p', 'Ctrl+P', ctrlP),
                              dugme('yapistir', 'Yapıştır', yapistir),
                              dugme(
                                'gorsel_yapistir',
                                '📋 Görsel',
                                gorselYapistir,
                              ),
                              IconButton(
                                key: const Key('oturum_gorsel_gonder'),
                                tooltip: 'Görsel gönder',
                                onPressed: gorselGonder,
                                icon: const Icon(
                                  Icons.add_photo_alternate_outlined,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              yaziAlani,
            ],
          ),
        ),
      ),
    );
    return TooltipVisibility(visible: false, child: sayfa);
  }
}

class _BasKonusDugmesi extends StatefulWidget {
  const _BasKonusDugmesi({required this.basKonus});
  final ValueChanged<bool> basKonus;

  @override
  State<_BasKonusDugmesi> createState() => _BasKonusDugmesiState();
}

class _BasKonusDugmesiState extends State<_BasKonusDugmesi> {
  int? _parmak;

  void _birak() {
    if (_parmak == null) return;
    _parmak = null;
    widget.basKonus(false);
  }

  @override
  void dispose() {
    _birak();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    key: const Key('terminal_konusma_modu'),
    onPointerDown: (e) {
      if (_parmak != null) return;
      _parmak = e.pointer;
      widget.basKonus(true);
      setState(() {});
    },
    onPointerUp: (e) {
      if (_parmak != e.pointer) return;
      _birak();
      setState(() {});
    },
    onPointerCancel: (e) {
      if (_parmak != e.pointer) return;
      _birak();
      setState(() {});
    },
    child: Tooltip(
      message: 'Basılı tut: Space',
      child: Semantics(
        button: true,
        label: 'Space tuşunu basılı tut',
        child: CamKatman.yuzen(
          daire: true,
          secili: _parmak != null,
          genislik: 48,
          yukseklik: 48,
          child: Center(
            child: Icon(
              _parmak == null ? Icons.mic_none : Icons.mic,
              color: _parmak == null
                  ? GloryCamTemasi.of(context).vurguMetin
                  : Renk.vurguUstu,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Görüntü çizilebilir mi? `debugDisposed` yalnız debug derlemede çalışır,
/// release'te hata fırlatır (1.10.19 beyaz ekranı). Bırakılmış görüntüde
/// `clone()` her modda hata verir; ucuz bir tutamaç kopyasıyla denetlenir.
bool goruntuCanli(ui.Image k) {
  try {
    k.clone().dispose();
    return true;
  } catch (_) {
    return false;
  }
}
