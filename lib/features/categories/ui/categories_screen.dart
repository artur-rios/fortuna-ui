/// The category tree (UC-26).
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/dialogs.dart';
import '../../session/ui/sign_out_action.dart';
import '../data/category_repository.dart';
import '../state/category_providers.dart';
import 'category_editor.dart';
import 'reassign_dialog.dart';

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tree = ref.watch(categoryTreeProvider);

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Categories'),
          actions: const [SignOutAction()],
        ),
      ),
      floatingActionButton: tree.hasValue
          ? FloatingActionButton.extended(
              onPressed: () => showCategoryEditor(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('New category'),
            )
          : null,
      body: tree.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _Failed(
          message: error is CategoriesUnavailable
              ? error.message
              : 'The categories could not be loaded.',
          onRetry: () => ref.invalidate(categoryTreeProvider),
        ),
        data: (data) => data.isEmpty
            ? _Empty(onCreate: () => showCategoryEditor(context, ref))
            : _Tree(tree: data),
      ),
    );
  }
}

class _Tree extends ConsumerWidget {
  const _Tree({required this.tree});

  final CategoryTree tree;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView(
    // The keyline: the list on the page's inset and its rows none of their
    // own, so each root starts under the title. The end leaves the floating
    // button room to clear the last row.
    padding: EdgeInsets.fromLTRB(
      context.bifrostPageInset,
      BifrostSpace.s12,
      context.bifrostPageInset,
      BifrostSpace.s56 + BifrostSpace.s32,
    ),
    children: [
      for (final root in tree.roots)
        _CategoryNode(category: root, tree: tree, depth: 0),
    ],
  );
}

class _CategoryNode extends ConsumerWidget {
  const _CategoryNode({
    required this.category,
    required this.tree,
    required this.depth,
  });

  final Category category;
  final CategoryTree tree;
  final int depth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tile = ListTile(
      // A child is indented a step per level under its parent.
      contentPadding: EdgeInsetsDirectional.only(
        start: depth * BifrostSpace.s20,
      ),
      leading: Icon(
        category.children.isEmpty ? Icons.label_outline : Icons.folder_outlined,
        size: BifrostSpace.s20,
      ),
      title: Text(category.name),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit ${category.name}',
            onPressed: () =>
                showCategoryEditor(context, ref, editing: category),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete ${category.name}',
            onPressed: () => _delete(context, ref),
          ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        tile,
        for (final child in category.children)
          _CategoryNode(category: child, tree: tree, depth: depth + 1),
      ],
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        title: 'Delete ${category.name}?',
        content: Text(
          category.children.isEmpty
              ? 'It can be restored afterwards.'
              : 'It has ${category.children.length} categories beneath it. '
                    'It can be restored afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    final failure = await ref.read(categoryActionsProvider).delete(category.id);
    if (failure == null || !context.mounted) return;

    // AF-03. The API refused — usually because transactions still reference
    // this category. Its reason is shown, and reassignment offered rather than
    // leaving the user to work out what to do about it.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(failure.message),
        action: SnackBarAction(
          label: 'Reassign',
          onPressed: () => showReassignDialog(context, ref, from: category),
        ),
        duration: const Duration(seconds: 8),
      ),
    );
  }
}

/// `AF-06`.
class _Empty extends StatelessWidget {
  const _Empty({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) => BifrostEmptyState(
    icon: Icons.label_outline,
    title: 'No categories yet',
    message: 'Categories are how spending is grouped and budgeted.',
    action: FilledButton(
      onPressed: onCreate,
      child: const Text('Create the first one'),
    ),
  );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) =>
      BifrostErrorState(title: message, onRetry: onRetry, retryLabel: 'Retry');
}
