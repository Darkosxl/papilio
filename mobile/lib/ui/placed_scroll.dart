import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A scroll controller that can stand at a place in the text from the first
/// picture on. The place is known only once the text around it is laid out, so
/// it is set during that layout, not by scrolling there.
class PlacedScroll extends ScrollController {
  /// Where to stand, asked at every layout until it gives an answer.
  double? Function()? goal;

  /// How far the content reaches below offset 0, when it also reaches above.
  double? Function()? below;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _Position(this, physics: physics, context: context, oldPosition: oldPosition, initialPixels: initialScrollOffset);
}

class _Position extends ScrollPositionWithSingleContext {
  _Position(this.owner, {required super.physics, required super.context, super.oldPosition, super.initialPixels});
  final PlacedScroll owner;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // Flutter's own end is never above offset 0, which would leave an empty
    // space under a text that is opened near its end.
    final below = owner.below?.call();
    final max = below == null ? maxScrollExtent : math.max(minScrollExtent, below - viewportDimension);
    final to = owner.goal?.call();
    if (to != null) {
      owner.goal = null;
      final there = to.clamp(minScrollExtent, max);
      if (there != pixels) {
        correctPixels(there);
        return false; // laid out again, there
      }
    }
    return super.applyContentDimensions(minScrollExtent, max);
  }
}
