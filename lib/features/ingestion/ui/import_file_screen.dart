/// Importing a file (UC-32).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/offline_capabilities.dart';
import '../../../shared/widgets/offline_unavailable.dart';
import '../../holdings/data/account_repository.dart' show FinancialAccount;
import '../../holdings/data/credit_card_repository.dart' show CreditCard;
import '../../holdings/state/account_providers.dart';
import '../../holdings/state/credit_card_providers.dart';
import '../../session/ui/sign_out_action.dart';
import '../data/import_upload_repository.dart';
import '../state/import_upload_controller.dart';

class ImportFileScreen extends ConsumerWidget {
  const ImportFileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appBar = bifrostPageBar(
      context,
      AppBar(
        title: const Text('Import a file'),
        actions: const [SignOutAction()],
      ),
    );

    // Offline, the core has no parser: no file is offered for a refusal.
    final unavailable = ref.watch(
      offlineUnavailableProvider(OfflineFeature.fileImport),
    );
    if (unavailable != null) {
      return Scaffold(
        appBar: appBar,
        body: OfflineUnavailableNotice(reason: unavailable),
      );
    }

    final state = ref.watch(importUploadProvider);
    final controller = ref.read(importUploadProvider.notifier);

    // A form: one column at most `BifrostSizes.formMax` wide, on the
    // keyline. The list itself keeps the panel's width, so its scroll bar
    // stays at the panel's edge.
    return Scaffold(
      appBar: appBar,
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsetsDirectional.fromSTEB(
            context.bifrostPageInset,
            BifrostSpace.s16,
            math.max(
              context.bifrostPageInset,
              constraints.maxWidth -
                  context.bifrostPageInset -
                  BifrostSizes.formMax,
            ),
            BifrostSpace.s24,
          ),
          children: [
            Text(
              'The file is uploaded exactly as it is. Fortuna reads it; '
              'nothing here changes it.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: BifrostSpace.s24),

            for (final source in ImportSource.values) ...[
              _SourceCard(
                source: source,
                enabled: state is! ImportUploading,
                onChoose: () => unawaited(controller.choose(source)),
              ),
              const SizedBox(height: BifrostSpace.s12),
            ],

            const SizedBox(height: BifrostSpace.s12),
            _StateView(state: state),
          ],
        ),
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.source,
    required this.enabled,
    required this.onChoose,
  });

  final ImportSource source;
  final bool enabled;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final choose = FilledButton.tonal(
      // The button changes parent when the window crosses the layout
      // threshold: the key moves its state (and focus) with it.
      key: GlobalObjectKey(source),
      onPressed: enabled ? onChoose : null,
      child: const Text('Choose file'),
    );
    // On a phone the button goes under the words rather than beside them,
    // so the description keeps the card's width.
    final stacked = context.bifrostWindowClass == BifrostWindowClass.compact;

    final tile = ListTile(
      leading: Icon(
        source == ImportSource.excel
            ? Icons.table_chart_outlined
            : Icons.picture_as_pdf_outlined,
      ),
      title: Text(source.label),
      subtitle: Text(
        '${source.description}\nAccepts ${source.acceptedTypesLabel}.',
      ),
      isThreeLine: true,
      trailing: stacked ? null : choose,
    );

    return Card(
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tile,
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    BifrostSpace.s16,
                    0,
                    BifrostSpace.s16,
                    BifrostSpace.s12,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: choose,
                  ),
                ),
              ],
            )
          : tile,
    );
  }
}

class _StateView extends ConsumerWidget {
  const _StateView({required this.state});

  final ImportState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(importUploadProvider.notifier);
    final colors = BifrostColors.of(context);

    return switch (state) {
      ImportIdle() => const SizedBox.shrink(),

      // AF-01, AF-02: refused before anything was sent, naming why.
      ImportRejected(:final reason) => _Notice(
        icon: Icons.block_outlined,
        colour: colors.error,
        title: 'That file was not sent',
        body: reason,
      ),

      ImportReady(:final upload) => _Notice(
        icon: Icons.description_outlined,
        colour: colors.info,
        title: upload.fileName,
        titleIsData: true,
        body: '${(upload.sizeBytes / 1024).round()} KB, ready to send.',
        child: _RequestForm(
          key: ValueKey(upload),
          source: upload.source,
          onSubmit: (request) => unawaited(controller.upload(request)),
        ),
      ),

      ImportUploading(:final upload) => _Notice(
        icon: Icons.upload_outlined,
        colour: colors.info,
        title: 'Sending ${upload.fileName}…',
        body: 'The file is being uploaded exactly as it is.',
        progress: true,
      ),

      // AF-04, AF-05: the reason, and the same file offered again.
      ImportFailed(:final upload, :final reason, :final canRetry) => _Notice(
        icon: Icons.error_outline,
        colour: colors.error,
        title: 'The import did not start',
        body: reason,
        action: canRetry
            ? FilledButton(
                onPressed: () => unawaited(controller.retry()),
                child: Text('Try ${upload.fileName} again'),
              )
            : null,
      ),

      ImportStarted() => _Notice(
        icon: Icons.check_circle_outline,
        colour: colors.success,
        title: 'The import has started',
        body:
            'It runs on the instance. You can follow it under Imports, and '
            'it keeps going if you leave this screen.',
        action: TextButton(
          onPressed: controller.reset,
          child: const Text('Import another file'),
        ),
      ),
    };
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.colour,
    required this.title,
    required this.body,
    this.action,
    this.child,
    this.progress = false,
    this.titleIsData = false,
  });

  final IconData icon;
  final Color colour;
  final String title;

  /// Whether the title is data (a file's name), drawn in the mono style.
  final bool titleIsData;
  final String body;
  final Widget? action;

  /// What the notice asks for, under its text.
  final Widget? child;
  final bool progress;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(BifrostSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: colour),
              const SizedBox(width: BifrostSpace.s12),
              Expanded(
                child: Text(
                  title,
                  style: titleIsData
                      ? BifrostTextStyles.mono
                      : Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: BifrostSpace.s8),
          Text(body),
          if (child case final Widget child) ...[
            const SizedBox(height: BifrostSpace.s16),
            child,
          ],
          if (progress) ...[
            const SizedBox(height: BifrostSpace.s12),
            const LinearProgressIndicator(),
          ],
          if (action case final Widget action) ...[
            const SizedBox(height: BifrostSpace.s12),
            Align(alignment: Alignment.centerRight, child: action),
          ],
        ],
      ),
    ),
  );
}

/// Where the file's transactions go and, for a workbook, which columns hold
/// what (#112). The API refuses an import without them.
class _RequestForm extends ConsumerStatefulWidget {
  const _RequestForm({required this.source, required this.onSubmit, super.key});

  final ImportSource source;
  final ValueChanged<ImportRequest> onSubmit;

  @override
  ConsumerState<_RequestForm> createState() => _RequestFormState();
}

class _RequestFormState extends ConsumerState<_RequestForm> {
  final _date = TextEditingController();
  final _amount = TextEditingController();
  final _direction = TextEditingController();
  final _description = TextEditingController();
  final _category = TextEditingController();
  final _externalId = TextEditingController();
  var _createMissingCategories = false;
  String? _targetId;
  String? _error;

  bool get _workbook => widget.source == ImportSource.excel;

  @override
  void dispose() {
    for (final controller in [
      _date,
      _amount,
      _direction,
      _description,
      _category,
      _externalId,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// The holdings this source can import into: a PDF invoice belongs to a
  /// card; a workbook to an account or a card.
  List<({ImportTarget target, String label})> _targets() => [
    if (_workbook)
      for (final account
          in ref.watch(selectableAccountsProvider).value ??
              const <FinancialAccount>[])
        (
          target: ImportTarget(id: account.id, kind: ImportTargetKind.account),
          label: '${account.name} · ${account.currencyCode}',
        ),
    for (final card
        in ref.watch(creditCardsProvider).value ?? const <CreditCard>[])
      (
        target: ImportTarget(id: card.id, kind: ImportTargetKind.creditCard),
        label: '${card.name} · ${card.currencyCode} (card)',
      ),
  ];

  void _submit(List<({ImportTarget target, String label})> targets) {
    final target = targets
        .where((option) => option.target.id == _targetId)
        .firstOrNull
        ?.target;
    if (target == null) {
      setState(
        () => _error = _workbook
            ? 'Choose the account or card the transactions belong to.'
            : 'Choose the card this invoice belongs to.',
      );
      return;
    }

    final mapping = _workbook
        ? ColumnMapping(
            date: _date.text,
            amount: _amount.text,
            direction: _direction.text,
            description: _description.text,
            category: _category.text,
            externalId: _externalId.text,
            createMissingCategories: _createMissingCategories,
          )
        : null;
    if (mapping?.problem case final problem?) {
      setState(() => _error = problem);
      return;
    }

    setState(() => _error = null);
    widget.onSubmit(ImportRequest(target: target, mapping: mapping));
  }

  Widget _column(String key, String label, TextEditingController controller) =>
      Padding(
        padding: const EdgeInsets.only(bottom: BifrostSpace.s12),
        child: TextField(
          key: Key(key),
          controller: controller,
          decoration: InputDecoration(labelText: label),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final targets = _targets();
    final loading =
        ref.watch(creditCardsProvider).isLoading ||
        (_workbook && ref.watch(selectableAccountsProvider).isLoading);

    if (loading) return const LinearProgressIndicator();
    if (targets.isEmpty) {
      return Text(
        _workbook
            ? 'Add an account or a credit card first: an import needs one to '
                  'record its transactions on.'
            : 'Add a credit card first: an invoice is imported onto its card.',
        key: const Key('import.noTarget'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: const Key('import.target'),
          initialValue: _targetId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: _workbook ? 'Account or card' : 'Credit card',
          ),
          items: [
            for (final option in targets)
              DropdownMenuItem(
                value: option.target.id,
                child: Text(option.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => setState(() => _targetId = value),
        ),
        if (_workbook) ...[
          const SizedBox(height: BifrostSpace.s16),
          Text(
            'Name each column as its header reads in the workbook.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: BifrostSpace.s12),
          _column('import.dateColumn', 'Date column', _date),
          _column('import.amountColumn', 'Amount column', _amount),
          _column(
            'import.directionColumn',
            'Direction column (expense or earning)',
            _direction,
          ),
          _column(
            'import.descriptionColumn',
            'Description column (optional)',
            _description,
          ),
          _column(
            'import.categoryColumn',
            'Category column (optional)',
            _category,
          ),
          _column(
            'import.externalIdColumn',
            'Reference column (optional)',
            _externalId,
          ),
          CheckboxListTile(
            key: const Key('import.createCategories'),
            value: _createMissingCategories,
            onChanged: (on) =>
                setState(() => _createMissingCategories = on ?? false),
            title: const Text('Create the categories it names that I lack'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ],
        if (_error case final message?) ...[
          const SizedBox(height: BifrostSpace.s8),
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
              Expanded(
                child: Text(message, key: const Key('import.requestError')),
              ),
            ],
          ),
        ],
        const SizedBox(height: BifrostSpace.s12),
        // The form's primary action, the column's full width.
        FilledButton(
          key: const Key('import.submit'),
          onPressed: () => _submit(targets),
          child: const Text('Import this file'),
        ),
      ],
    );
  }
}
