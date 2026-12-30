import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:papilio/theme.dart';
import 'package:pdfrx/pdfrx.dart';

/// A paper that has no text version: its own pages, one under the other, in the
/// reader's scroll view. Only pages near the screen are drawn; the others give
/// their pictures back.
class PdfPages extends StatelessWidget {
  const PdfPages({super.key, required this.path, required this.failed, required this.onPages});
  final String path;

  /// Gets the shape of every page, height by width, once the file is open.
  final void Function(List<double>) onPages;

  /// How high page [i] stands in a column of [width], with the space above it.
  static double height(List<double> shapes, int i, double width) => shapes[i] * width + (i == 0 ? 0 : 8);

  /// What stands here when the file cannot be read.
  final Widget failed;

  @override
  Widget build(BuildContext context) => PdfDocumentViewBuilder.file(
        path,
        // holds the place, so what follows the pages does not show before them
        loadingBuilder: (context) => SliverToBoxAdapter(child: SizedBox(height: MediaQuery.sizeOf(context).height)),
        errorBuilder: (_, _, _) => SliverToBoxAdapter(child: failed),
        builder: (context, document) {
          final pages = document?.pages ?? const <PdfPage>[];
          final shapes = [for (final p in pages) p.height / p.width];
          onPages(shapes);
          // every height is known, so he can stand on page 80 without the 79 before
          return SliverVariedExtentList.builder(
            itemExtentBuilder: (i, box) => i < shapes.length ? height(shapes, i, box.crossAxisExtent) : null,
            itemCount: pages.length,
            itemBuilder: (context, i) => Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: Semantics(
                image: true,
                label: 'Page ${i + 1} of ${pages.length}',
                child: AspectRatio(
                  aspectRatio: pages[i].width / pages[i].height,
                  child: PdfPageZoom(document: document, number: i + 1),
                ),
              ),
            ),
          );
        },
      );
}

/// One page in its own frame. Two fingers enlarge it where they are, up to
/// five times; enlarged, one finger moves it, and what the finger moves beyond
/// the page's edge moves the article. Back to the frame's width by pinching,
/// or by itself once the page has left the screen.
class PdfPageZoom extends StatefulWidget {
  const PdfPageZoom({super.key, required this.document, required this.number});
  final PdfDocument? document;
  final int number;

  @override
  State<PdfPageZoom> createState() => PdfPageZoomState();
}

class PdfPageZoomState extends State<PdfPageZoom> {
  static const most = 5.0;

  double scale = 1;
  Offset shift = Offset.zero;

  /// Enlarged pages are drawn again with more points, so the letters stay
  /// sharp; never finer than 300 to the inch.
  double _drawn = 1;

  void _update(ScaleUpdateDetails d) {
    final size = context.size!;
    final next = (scale * d.scale / _last).clamp(1.0, most);
    _last = d.scale;
    // the point under the fingers stays under them
    final to = d.localFocalPoint - (d.localFocalPoint - d.focalPointDelta - shift) * (next / scale);
    final held = Offset(
      to.dx.clamp(size.width * (1 - next), 0.0),
      to.dy.clamp(size.height * (1 - next), 0.0),
    );
    final over = to.dy - held.dy;
    if (over != 0 && d.pointerCount == 1) {
      final article = Scrollable.maybeOf(context)?.position;
      if (article != null) article.jumpTo((article.pixels - over).clamp(article.minScrollExtent, article.maxScrollExtent));
    }
    setState(() {
      scale = next;
      shift = held;
    });
  }

  double _last = 1;

  void _end(ScaleEndDetails _) => setState(() {
        if (scale < 1.05) {
          scale = 1;
          shift = Offset.zero;
        }
        _drawn = scale;
      });

  @override
  Widget build(BuildContext context) => ClipRect(
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            _Pinch: GestureRecognizerFactoryWithHandlers<_Pinch>(
              () => _Pinch(() => scale > 1),
              (r) => r
                ..onStart = ((_) => _last = 1)
                ..onUpdate = _update
                ..onEnd = _end,
            ),
          },
          child: Transform(
            transform: Matrix4.identity()
              ..translateByDouble(shift.dx, shift.dy, 0, 1)
              ..scaleByDouble(scale, scale, 1, 1),
            child: PdfPageView(
              document: widget.document,
              pageNumber: widget.number,
              pageSizeCallback: (box, page, _) {
                final fit = math.min(box.width / page.width, box.height / page.height);
                final s = math.min(300 / 72, fit * _drawn.ceil());
                return Size(page.width * s, page.height * s);
              },
              decorationBuilder: (context, size, page, image) => ColoredBox(color: paper, child: image),
            ),
          ),
        ),
      );
}

/// Takes two fingers at once, before the article's scrolling can; and one
/// finger too while the page is enlarged. One finger on a page at its own
/// size is left to the article.
class _Pinch extends ScaleGestureRecognizer {
  _Pinch(this.enlarged);
  final bool Function() enlarged;

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    // after the event, since only then it is known where the fingers are
    if (event is PointerDownEvent && (pointerCount > 1 || enlarged())) resolve(GestureDisposition.accepted);
  }
}
