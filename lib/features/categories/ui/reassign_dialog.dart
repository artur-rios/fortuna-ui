/// Moving a category's transactions elsewhere (UC-26 step 5, AF-03, AF-04).
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/dialogs.dart';
import '../data/category_repository.dart';
import '../state/category_providers.dart';

Future<void> showReassignDialog(
  BuildContext context,
  WidgetRef ref, {
  required Category from,
}) => showAppDialogRoute<void>(
  context: context,
  size: BifrostDialogSize.confirmation,
  builder: (context) => _ReassignDialog(from: from),
);

class _ReassignDialog extends ConsumerStatefulWidget {
  const _ReassignDialog({required this.from});

  final Category from;

  @override
  ConsumerState<_ReassignDialog> createState() => _ReassignDialogState();
}

class _ReassignDialogState extends ConsumerState<_ReassignDialog> {
  String? _targetId;
  String? _refusal;
  bool _submitting = false;

  @override
  Widget build(BuildContext context) {
    final tree = ref.watch(categoryTreeProvider).value;

    // AF-04: reassigning to the same category is refused, so it is not offered.
    final candidates = [
      for (final candidate in tree?.all ?? const <Category>[])
        if (candidate.id != widget.from.id) candidate,
    ];

    return BifrostDialogLayout(
      title: 'Move transactions out of ${widget.from.name}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Every transaction in this category, and in the categories beneath '
            'it, moves to the one you choose.',
          ),
          const SizedBox(height: BifrostSpace.s16),
          DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: _targetId,
            decoration: const InputDecoration(labelText: 'Move them to'),
            items: [
              for (final candidate in candidates)
                DropdownMenuItem<String?>(
                  value: candidate.id,
                  child: Text(candidate.name),
                ),
            ],
            onChanged: (value) => setState(() => _targetId = value),
          ),
          if (_refusal case final String refusal) ...[
            const SizedBox(height: BifrostSpace.s16),
            // The error's icon in its colour, the words in the text colour.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: BifrostSpace.s20,
                  color: BifrostColors.of(context).error,
                ),
                const SizedBox(width: BifrostSpace.s8),
                Expanded(child: Text(refusal)),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submitting || _targetId == null ? null : _submit,
          child: const Text('Move'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _refusal = null;
    });

    final failure = await ref
        .read(categoryActionsProvider)
        .reassign(fromId: widget.from.id, toId: _targetId!);

    if (!mounted) return;

    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _submitting = false;
      _refusal = failure.message;
    });
  }
}
