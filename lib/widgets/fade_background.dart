import 'package:flutter/material.dart';

class FadeBackground extends StatelessWidget {
  const FadeBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: Theme.of(context).scaffoldBackgroundColor);
  }
}
