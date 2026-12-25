/// Defining, editing and deleting a recurring commitment (UC-23, steps 2 to 4
/// and AF-01 to AF-05).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/money_parser.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/result/result.dart';
import '../../../core/time/clock.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../categories/data/category_repository.dart' show Category;
import '../../categories/state/category_providers.dart';
import '../../holdings/state/account_providers.dart';
import '../../holdings/state/credit_card_providers.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../transactions/data/transaction_repository.dart' show Direction;
import '../data/recurring_repository.dart';
import '../state/recurring_providers.dart';

/// AF-03, stated before an edit is saved and again once it is.
const futureOccurrencesOnly =
    'Changes apply from the next occurrence. Transactions already recorded '
    'keep what they recorded.';

/// AF-04, as the API defines a deletion: the rule stops, and what it recorded
/// stays.
const deletionKeepsRecorded =
    'No more transactions will be recorded from this rule. Transactions it '
    'has already recorded are kept.';

Future<void> showRecurringEditor(BuildContext context, {RecurringRule? rule}) =>
    // A sheet on a phone, whose title wraps: the full-screen form's bar
    // cuts "New recurring commitment" at 360 px.
    showAppDialogRoute<void>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => RecurringEditor(rule: rule),
    );

/// One account or card the rule may be recorded on.
typedef _Holding = ({String id, String label, String currency, bool isCard});

class RecurringEditor extends ConsumerStatefulWidget {
  const RecurringEditor({this.rule, super.key});

  final RecurringRule? rule;

  @override
  ConsumerState<RecurringEditor> createState() => _RecurringEditorState();
}

class _RecurringEditorState extends ConsumerState<RecurringEditor> {
  late final _amount = TextEditingController(
    text: widget.rule?.amount.asApiString ?? '',
  );
  late final _description = TextEditingController(
    text: widget.rule?.description ?? '',
  );
  late final _counterparty = TextEditingController(
    text: widget.rule?.counterpartyName ?? '',
  );

  late Direction _direction = widget.rule?.direction ?? Direction.expense;
  late String? _holdingId =
      widget.rule?.financialAccountId ?? widget.rule?.creditCardId;
  late String? _categoryId = widget.rule?.categoryId;
  late Frequency? _frequency = widget.rule == null
      ? Frequency.monthly
      : widget.rule!.frequency;
  late DateTime? _startsOn = widget.rule?.startsOn ?? _today();
  late DateTime? _endsOn = widget.rule?.endsOn;

  String? _error;
  var _busy = false;

  bool get _isNew => widget.rule == null;

  DateTime _today() {
    final now = ref.read(clockProvider)();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _counterparty.dispose();
    super.dispose();
  }

  List<_Holding> _holdings() {
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final cards = ref.watch(creditCardsProvider).value ?? const [];
    return [
      for (final account in accounts)
        // A deleted account is not offered, but the one a rule already uses
        // is kept, so the rule reads as it is.
        if (!account.isDeleted || account.id == widget.rule?.financialAccountId)
          (
            id: account.id,
            label: '${account.name} · ${account.currencyCode}',
            currency: account.currencyCode,
            isCard: false,
          ),
      for (final card in cards)
        (
          id: card.id,
          label: '${card.name} · ${card.currencyCode} (card)',
          currency: card.currencyCode,
          isCard: true,
        ),
    ];
  }

  String? _trimmed(TextEditingController controller) {
    final text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  Future<void> _save(List<_Holding> holdings) async {
    final parser = MoneyParser(
      SupportedLocales.tagOf(ref.read(preferencesProvider).locale),
    );
    final holding = holdings.where((h) => h.id == _holdingId).firstOrNull;

    // Step 3, AF-01 among it.
    final problem = RecurringRules.validate(
      amountText: _amount.text,
      holdingId: holding?.id,
      categoryId: _categoryId,
      frequency: _frequency,
      startsOn: _startsOn,
      endsOn: _endsOn,
      isReadableAmount: (text) => parser.parse(text) != null,
      isPositiveAmount: parser.isPositive,
    );
    if (problem != null) {
      setState(() => _error = problem.message);
      return;
    }

    setState(() {
      _error = null;
      _busy = true;
    });

    final draft = RecurringRuleDraft(
      amount: parser.parse(_amount.text)!.toString(),
      direction: _direction,
      categoryId: _categoryId!,
      financialAccountId: holding!.isCard ? null : holding.id,
      creditCardId: holding.isCard ? holding.id : null,
      frequency: _frequency!,
      startsOn: _startsOn!,
      endsOn: _endsOn,
      description: _trimmed(_description),
      counterparty: _trimmed(_counterparty),
    );
    final actions = ref.read(recurringActionsProvider);
    final result = _isNew
        ? await actions.create(draft)
        : await actions.update(widget.rule!.id, draft);

    _finish(
      result,
      done: _isNew
          ? 'Recurring commitment defined.'
          : 'Saved. $futureOccurrencesOnly',
    );
  }

  Future<void> _delete() async {
    final rule = widget.rule;
    if (rule == null) return;

    // AF-04: what happens to the recorded occurrences is said before, not
    // after, the user commits to it.
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        key: const Key('recurringDelete.dialog'),
        title: 'Delete this recurring commitment?',
        content: const Text(deletionKeepsRecorded),
        actions: [
          TextButton(
            key: const Key('recurringDelete.cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            key: const Key('recurringDelete.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    final result = await ref.read(recurringActionsProvider).delete(rule.id);
    _finish(
      result,
      done: 'Deleted. Transactions it recorded were not changed.',
    );
  }

  void _finish(Result<void> result, {required String done}) {
    if (!mounted) return;

    switch (result) {
      case Success<void>():
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).pop();
        messenger?.showSnackBar(SnackBar(content: Text(done)));
      // AF-05 among them: a rule that is gone, in the API's own words.
      case Failure<void>(:final message):
        setState(() {
          _error = message;
          _busy = false;
        });
    }
  }

  Future<DateTime?> _pick(DateTime? initial) => showDatePicker(
    context: context,
    initialDate: initial ?? _today(),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = DateFormat.yMMMd(
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    );
    final holdings = _holdings();
    final currency = holdings
        .where((h) => h.id == _holdingId)
        .firstOrNull
        ?.currency;
    final categories = [
      for (final category
          in ref.watch(categoryTreeProvider).value?.all ?? const <Category>[])
        if (!category.isDeleted || category.id == widget.rule?.categoryId)
          category,
    ];

    return BifrostDialogLayout(
      title: _isNew ? 'New recurring commitment' : 'Edit recurring commitment',
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<Direction>(
                key: const Key('recurringEditor.direction'),
                segments: [
                  for (final direction in Direction.values)
                    ButtonSegment(
                      value: direction,
                      label: Text(direction.label),
                    ),
                ],
                selected: {_direction},
                onSelectionChanged: _busy
                    ? null
                    : (selection) =>
                          setState(() => _direction = selection.first),
              ),
              const SizedBox(height: BifrostSpace.s12),
              TextField(
                key: const Key('recurringEditor.amount'),
                controller: _amount,
                autofocus: true,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Amount',
                  suffixText: currency,
                ),
              ),
              const SizedBox(height: BifrostSpace.s12),
              DropdownButtonFormField<String>(
                key: const Key('recurringEditor.holding'),
                isExpanded: true,
                initialValue: holdings.any((h) => h.id == _holdingId)
                    ? _holdingId
                    : null,
                decoration: const InputDecoration(labelText: 'Account or card'),
                items: [
                  for (final holding in holdings)
                    DropdownMenuItem(
                      value: holding.id,
                      child: Text(holding.label),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _holdingId = value),
              ),
              const SizedBox(height: BifrostSpace.s12),
              DropdownButtonFormField<String>(
                key: const Key('recurringEditor.category'),
                isExpanded: true,
                initialValue: categories.any((c) => c.id == _categoryId)
                    ? _categoryId
                    : null,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final category in categories)
                    DropdownMenuItem(
                      value: category.id,
                      child: Text(category.name),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _categoryId = value),
              ),
              const SizedBox(height: BifrostSpace.s12),
              // AF-02: only the frequencies the API recognizes are offered.
              DropdownButtonFormField<Frequency>(
                key: const Key('recurringEditor.frequency'),
                isExpanded: true,
                initialValue: _frequency,
                decoration: const InputDecoration(labelText: 'How often'),
                items: [
                  for (final frequency in Frequency.values)
                    DropdownMenuItem(
                      value: frequency,
                      child: Text(frequency.label),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _frequency = value),
              ),
              const SizedBox(height: BifrostSpace.s12),
              OutlinedButton.icon(
                key: const Key('recurringEditor.startsOn'),
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _startsOn == null
                      ? 'Choose when it starts'
                      : 'Starts ${date.format(_startsOn!)}',
                ),
                onPressed: _busy
                    ? null
                    : () async {
                        final picked = await _pick(_startsOn);
                        if (picked != null) setState(() => _startsOn = picked);
                      },
              ),
              const SizedBox(height: BifrostSpace.s8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('recurringEditor.endsOn'),
                      icon: const Icon(Icons.event_busy_outlined),
                      label: Text(
                        _endsOn == null
                            ? 'No end date'
                            : 'Ends ${date.format(_endsOn!)}',
                      ),
                      onPressed: _busy
                          ? null
                          : () async {
                              final picked = await _pick(_endsOn ?? _startsOn);
                              if (picked != null) {
                                setState(() => _endsOn = picked);
                              }
                            },
                    ),
                  ),
                  if (_endsOn != null)
                    IconButton(
                      key: const Key('recurringEditor.clearEnd'),
                      tooltip: 'Remove the end date',
                      onPressed: _busy
                          ? null
                          : () => setState(() => _endsOn = null),
                      icon: const Icon(Icons.clear),
                    ),
                ],
              ),
              const SizedBox(height: BifrostSpace.s12),
              TextField(
                key: const Key('recurringEditor.description'),
                controller: _description,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                ),
              ),
              const SizedBox(height: BifrostSpace.s12),
              TextField(
                key: const Key('recurringEditor.counterparty'),
                controller: _counterparty,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Counterparty (optional)',
                ),
              ),
              if (!_isNew) ...[
                const SizedBox(height: BifrostSpace.s12),
                Row(
                  key: const Key('recurringEditor.futureOnly'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: BifrostSpace.s8),
                    Expanded(
                      child: Text(
                        futureOccurrencesOnly,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
              if (_error case final message?) ...[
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
                    Expanded(
                      child: Text(
                        message,
                        key: const Key('recurringEditor.error'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!_isNew)
          TextButton(
            key: const Key('recurringEditor.delete'),
            onPressed: _busy ? null : () => unawaited(_delete()),
            child: Text(
              'Delete',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        TextButton(
          key: const Key('recurringEditor.cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('recurringEditor.save'),
          onPressed: _busy ? null : () => unawaited(_save(holdings)),
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_isNew ? 'Create' : 'Save'),
        ),
      ],
    );
  }
}
