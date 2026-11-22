import 'package:flutter/material.dart';

/// A compact, in-page filter panel for mobile and tablet headers.
class CollapsibleFilterPanel extends StatefulWidget {
  const CollapsibleFilterPanel({
    super.key,
    required this.summary,
    required this.child,
  });

  final String summary;
  final Widget child;

  @override
  State<CollapsibleFilterPanel> createState() => _CollapsibleFilterPanelState();
}

class _CollapsibleFilterPanelState extends State<CollapsibleFilterPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        expanded: _expanded,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.filter_alt_outlined),
          title: Text(
            '필터 · ${widget.summary}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
          onTap: () => setState(() => _expanded = !_expanded),
        ),
      ),
      if (_expanded) widget.child,
    ],
  );
}
