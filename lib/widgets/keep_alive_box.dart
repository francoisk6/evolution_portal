import 'package:flutter/widgets.dart';

/// Keeps [child] (and its state) alive inside a lazy list when it scrolls
/// out of view, e.g. a filter / chart header placed as a list's first item.
class KeepAliveBox extends StatefulWidget {
  final Widget child;
  const KeepAliveBox({super.key, required this.child});

  @override
  State<KeepAliveBox> createState() => _KeepAliveBoxState();
}

class _KeepAliveBoxState extends State<KeepAliveBox>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
