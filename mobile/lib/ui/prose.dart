import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:papilio/data/blocks.dart';
import 'package:papilio/theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the original in the phone's browser. Only web addresses.
Future<void> openOutside(String url) async {
  final u = Uri.tryParse(url);
  if (u == null || (u.scheme != 'https' && u.scheme != 'http')) return;
  try {
    await launchUrl(u, mode: LaunchMode.externalApplication);
  } catch (_) {} // no browser to open it with
}

const monoFonts = ['Menlo', 'Roboto Mono', 'monospace'];

TextStyle mono(TextStyle s, double scale) => s.copyWith(
      fontFamily: monoFonts.first,
      fontFamilyFallback: monoFonts.sublist(1),
      fontSize: s.fontSize! * scale,
      fontVariations: const [],
      fontFeatures: const [],
      letterSpacing: 0,
    );

/// One text made of runs: bold, italic, code, raised, lowered, links, formulas.
class Prose extends StatefulWidget {
  const Prose(this.text, {super.key, required this.style, this.lead, this.caps = false});
  final Inline text;
  final TextStyle style;

  /// A run-in label before the text.
  final String? lead;
  final bool caps;

  @override
  State<Prose> createState() => _ProseState();
}

class _ProseState extends State<Prose> {
  final List<TapGestureRecognizer> _links = [];

  void _forget() {
    for (final l in _links) {
      l.dispose();
    }
    _links.clear();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _forget();
    return Text.rich(TextSpan(style: widget.style, children: [
      if (widget.lead != null) ...[
        TextSpan(text: widget.lead!.toUpperCase(), style: label.copyWith(height: widget.style.height)),
        const TextSpan(text: ' ', style: TextStyle(letterSpacing: 4)),
      ],
      for (final r in widget.text) _run(r),
    ]));
  }

  InlineSpan _run(Run r) {
    var s = widget.style;
    if (r.tex != null) return _inPlace(FittedBox(fit: BoxFit.scaleDown, child: formula(r.tex!, r.text, s, MathStyle.text)));
    if (r.bold) s = heavier(s, 650);
    if (r.italic) s = s.copyWith(fontStyle: FontStyle.italic);
    if (r.code) s = mono(s, .86);
    GestureRecognizer? tap;
    if (r.href != null) {
      s = s.copyWith(decoration: TextDecoration.underline, decorationThickness: 1);
      final t = TapGestureRecognizer()..onTap = () => openOutside(r.href!);
      _links.add(t);
      tap = t;
    }
    final text = widget.caps && !r.code ? r.text.toUpperCase() : r.text;
    if (!r.sup && !r.sub) return TextSpan(text: text, style: s, recognizer: tap);
    final size = s.fontSize!, small = s.copyWith(fontSize: size * .7, height: 1);
    return _inPlace(Transform.translate(
      offset: Offset(0, r.sup ? -size * .36 : size * .16),
      child: Text.rich(TextSpan(text: text, style: small, recognizer: tap)),
    ));
  }

  /// A widget standing on the line. The paragraph scales it with its own text,
  /// so it must not do that a second time.
  InlineSpan _inPlace(Widget w) => WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: MediaQuery.withNoTextScaling(child: w),
      );
}

/// A formula, or its plain-text form when it cannot be drawn.
Widget formula(String tex, String alt, TextStyle style, MathStyle size) => Semantics(
      label: alt,
      excludeSemantics: true,
      child: Math.tex(
        tex,
        mathStyle: size,
        textStyle: TextStyle(fontSize: style.fontSize, color: style.color),
        onErrorFallback: (_) => Text(alt, style: style),
      ),
    );
