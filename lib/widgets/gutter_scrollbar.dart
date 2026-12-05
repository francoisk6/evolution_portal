import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Width the scrollbar needs beside the content: thumb thickness plus its
/// cross-axis margins from the theme. Native phones draw a hair-thin overlay
/// bar, so they reserve nothing.
double scrollbarGutter(BuildContext context) {
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    return 0;
  }
  final t = ScrollbarTheme.of(context);
  final thickness = t.thickness?.resolve(<WidgetState>{}) ?? 8;
  final margin = t.crossAxisMargin ?? 0;
  return thickness + margin * 2;
}

/// A [Scrollbar] that sits in its own lane instead of on top of the content:
/// the scrolled child is inset by [scrollbarGutter] on the bar's side (right
/// for vertical, bottom for horizontal), so the thumb and track never cover
/// grid cells, amounts or buttons.
class GutterScrollbar extends StatelessWidget {
  const GutterScrollbar({
    super.key,
    required this.child,
    this.controller,
    this.thumbVisibility,
    this.trackVisibility,
    this.interactive,
    this.notificationPredicate,
    this.axis = Axis.vertical,
  });

  final Widget child;
  final ScrollController? controller;
  final bool? thumbVisibility;
  final bool? trackVisibility;
  final bool? interactive;
  final ScrollNotificationPredicate? notificationPredicate;

  /// Scroll direction of the scroll view this bar belongs to.
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final g = scrollbarGutter(context);
    return Scrollbar(
      controller: controller,
      thumbVisibility: thumbVisibility,
      trackVisibility: trackVisibility,
      interactive: interactive,
      notificationPredicate:
          notificationPredicate ?? defaultScrollNotificationPredicate,
      child: g == 0
          ? child
          : Padding(
              padding: axis == Axis.vertical
                  ? EdgeInsets.only(right: g)
                  : EdgeInsets.only(bottom: g),
              child: child,
            ),
    );
  }
}
