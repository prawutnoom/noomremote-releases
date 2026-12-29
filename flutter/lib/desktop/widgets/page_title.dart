import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';

/// The heading of a page that was opened from the main one, with the way back.
class PageTitle extends StatelessWidget {
  final String title;
  final VoidCallback onBack;

  const PageTitle(this.title, {Key? key, required this.onBack})
      : super(key: key);

  @override
  Widget build(BuildContext context) => Row(
        children: [
          IconButton(
            tooltip: translate('Back'),
            icon: const Icon(Icons.arrow_back, size: 20),
            splashRadius: 18,
            onPressed: onBack,
          ),
          const SizedBox(width: 4),
          Text(translate(title), style: Theme.of(context).textTheme.titleLarge),
        ],
      );
}
