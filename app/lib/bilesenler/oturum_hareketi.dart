import 'package:flutter/material.dart';

import '../tema.dart';

/// Kart girişini canlandırır. Canlı görüntü ve girdi yüzeyi sabit kalır.
class OturumKartGirisi extends StatelessWidget {
  const OturumKartGirisi({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (hareketAzaltMi(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, kart) => Opacity(
        opacity: .6 + .4 * t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: Transform.scale(scale: .98 + .02 * t, child: kart),
        ),
      ),
    );
  }
}

Widget oturumDugmeIcerigi(
  BuildContext context,
  Set<WidgetState> durum,
  Widget? child,
) {
  if (hareketAzaltMi(context)) return child ?? const SizedBox.shrink();
  return AnimatedScale(
    scale: durum.contains(WidgetState.pressed) ? .95 : 1,
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    child: child,
  );
}

class AltinHalka extends StatelessWidget {
  const AltinHalka({super.key});

  @override
  Widget build(BuildContext context) {
    final halka = SizedBox.square(
      dimension: 36,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: GloryCamTemasi.of(context).vurguMetin,
            width: 3,
          ),
        ),
      ),
    );
    return Semantics(
      label: 'Bekleniyor',
      child: hareketAzaltMi(context) ? halka : _Nabiz(child: halka),
    );
  }
}

class _Nabiz extends StatefulWidget {
  const _Nabiz({required this.child});
  final Widget child;

  @override
  State<_Nabiz> createState() => _NabizState();
}

class _NabizState extends State<_Nabiz> with SingleTickerProviderStateMixin {
  late final _nabiz = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat(reverse: true);
  late final _boyut = _nabiz.drive(
    Tween<double>(
      begin: .78,
      end: 1,
    ).chain(CurveTween(curve: Curves.easeInOut)),
  );

  @override
  void dispose() {
    _nabiz.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _boyut, child: widget.child);
}
