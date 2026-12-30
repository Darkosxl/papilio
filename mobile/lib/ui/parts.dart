import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:papilio/theme.dart';

/// The ground every screen stands on. A strip of it stays behind the status
/// bar, so text scrolling up does not run through the clock.
class Ground extends StatelessWidget {
  const Ground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: statusBar,
        child: ColoredBox(
          color: ground,
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Literata', color: ink, decoration: TextDecoration.none),
            child: Stack(fit: StackFit.expand, children: [
              child,
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: MediaQuery.paddingOf(context).top,
                child: const IgnorePointer(child: ColoredBox(color: ground)),
              ),
            ]),
          ),
        ),
      );
}

/// The prototype's distance from the top; more only where a phone's status bar
/// needs it.
double top(BuildContext context, double drawn) => math.max(drawn, MediaQuery.paddingOf(context).top + 6);

/// Something to tap that looks like nothing but its words.
class Tap extends StatelessWidget {
  const Tap({super.key, required this.onTap, required this.child, this.label, this.selected, this.toggled, this.actions});
  final VoidCallback? onTap;
  final Widget child;
  final String? label;
  final bool? selected, toggled;

  /// What else can be done with it, by name, for someone who cannot see it.
  final Map<String, VoidCallback>? actions;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        selected: selected,
        toggled: toggled,
        excludeSemantics: label != null,
        onTap: onTap,
        customSemanticsActions: actions == null ? null : {for (final a in actions!.entries) CustomSemanticsAction(label: a.key): a.value},
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
      );
}

/// A thin arrow, one em wide, standing on the line like a letter. Neither
/// typeface has the drawn one (Jost has none, Literata's is short and heavy).
InlineSpan arrow(TextStyle style, {bool left = false}) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: CustomPaint(size: _arrowSize(style), painter: _Arrow(style.color!, left)),
    );

Size _arrowSize(TextStyle s) => Size(s.fontSize!, s.fontSize! * .5);

class _Arrow extends CustomPainter {
  const _Arrow(this.color, this.left);
  final Color color;
  final bool left;

  @override
  void paint(Canvas canvas, Size size) {
    if (left) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final em = size.width, y = size.height * .54, tip = em * .84, head = em * .14;
    canvas.drawPath(
      Path()
        ..moveTo(em * .18, y)
        ..lineTo(tip, y)
        ..moveTo(tip - head, y - head)
        ..lineTo(tip, y)
        ..lineTo(tip - head, y + head),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = em * .062,
    );
  }

  @override
  bool shouldRepaint(_Arrow old) => old.color != color || old.left != left;
}

/// Words with a line under (or through) them. The line lies where the CSS puts
/// it, [offset] below the baseline, which Flutter's own underline cannot do.
class Lined extends StatelessWidget {
  const Lined(this.text, {super.key, required this.style, this.offset = 4, this.through = false, this.arrowed = false});
  final String text;
  final TextStyle style;
  final double offset;
  final bool through, arrowed;

  @override
  Widget build(BuildContext context) {
    if (through) {
      return Text(text, style: style.copyWith(decoration: TextDecoration.lineThrough, decorationThickness: 1));
    }
    final span = TextSpan(text: arrowed ? '$text ' : text, style: style, children: [if (arrowed) arrow(style)]);
    return CustomPaint(foregroundPainter: _Line(span, offset, MediaQuery.textScalerOf(context), arrowed), child: Text.rich(span));
  }
}

class _Line extends CustomPainter {
  _Line(this.span, this.offset, this.scaler, this.arrowed);
  final TextSpan span;
  final double offset;
  final TextScaler scaler;
  final bool arrowed;

  @override
  void paint(Canvas canvas, Size size) {
    final style = span.style!, t = TextPainter(text: span, textScaler: scaler, textDirection: TextDirection.ltr);
    if (arrowed) {
      final s = _arrowSize(style) * (scaler.scale(style.fontSize!) / style.fontSize!);
      t.setPlaceholderDimensions([
        PlaceholderDimensions(size: s, alignment: PlaceholderAlignment.baseline, baseline: TextBaseline.alphabetic, baselineOffset: s.height),
      ]);
    }
    t.layout(maxWidth: size.width + .01);
    for (final l in t.computeLineMetrics()) {
      canvas.drawRect(Rect.fromLTWH(l.left, (l.baseline + offset).roundToDouble(), l.width, 1), Paint()..color = style.color!);
    }
    t.dispose();
  }

  @override
  bool shouldRepaint(_Line old) => old.span != span || old.offset != offset || old.scaler != scaler;
}

/// A title set with care for its line ends: no lone word on the last line
/// (`text-wrap: pretty`), or all lines about equally long (`balance`).
class Shaped extends StatelessWidget {
  const Shaped(this.text, {super.key, required this.style, this.balance = false});
  final String text;
  final TextStyle style;
  final bool balance;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        var style = this.style;
        final t = TextPainter(
          text: TextSpan(text: text, style: style),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: TextDirection.ltr,
        )..layout();
        var word = t.minIntrinsicWidth; // of the longest one; true only while nothing is cut
        // With very large text one long word may be wider than the phone:
        // a little smaller is better than cut in two.
        if (word > box.maxWidth) {
          style = style.copyWith(fontSize: style.fontSize! * (box.maxWidth - 2) / word);
          t
            ..text = TextSpan(text: text, style: style)
            ..layout();
          word = t.minIntrinsicWidth;
        }
        t.layout(maxWidth: box.maxWidth);
        var lines = t.computeLineMetrics();
        final count = lines.length, full = box.maxWidth;
        var width = full;
        if (count > 1) {
          // the narrowest box that needs no further line, or the first in
          // which the last line is no longer a stub
          for (var w = full; w >= full / 2 && w >= word; w -= 2) {
            t.layout(maxWidth: w);
            lines = t.computeLineMetrics();
            if (lines.length > count) break;
            width = w;
            if (!balance && lines.last.width >= full / 3) break;
          }
          if (!balance && lines.last.width < full / 3) width = full;
        }
        t.dispose();
        return Align(alignment: Alignment.topLeft, child: SizedBox(width: count > 1 ? width : null, child: Text(text, style: style)));
      });
}

/// Weekday or place, the large line, and the sentence below it.
class PageHead extends StatelessWidget {
  const PageHead({super.key, this.kick, this.title, this.line, this.after});
  final String? kick, title, line, after;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 56),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (kick != null)
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(kick!.toUpperCase(), semanticsLabel: kick, style: kicker)),
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(header: true, child: Text(title!, style: serif(31, height: 1.08, optical: 36, spacing: -.012))),
            ),
          if (line != null) Text(line!, style: sans(15, height: 1.35, color: ink2)),
          if (after != null) Padding(padding: EdgeInsets.only(top: line == null ? 0 : 4), child: Text(after!, style: sans(15, height: 1.35, color: ink2))),
        ]),
      );
}
