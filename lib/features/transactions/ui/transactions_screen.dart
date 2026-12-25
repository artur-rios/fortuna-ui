/// The spreadsheet view (UC-25).
///
/// Four states and nothing between them (`FR-PS-10`): loading, loaded, empty
/// and failed. The empty state is not the failed one — "you have no records
/// matching this" and "we could not ask" are different facts, and a user who
/// cannot tell them apart will either widen a filter that was fine or trust a
/// screen that told them nothing.
///
/// `AF-07` and `FR-PS-11` fall out of how the page is keyed: the request is
/// keyed on the view, so changing a filter is a *different* request rather
/// than a mutation of the current one. The previous page is therefore never
/// shown as though it answered the new question.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/network/offline_capabilities.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../shared/widgets/offline_unavailable.dart';
import '../../categories/data/category_repository.dart';
import '../../categories/state/category_providers.dart';
import '../../holdings/data/account_repository.dart';
import '../../holdings/state/account_providers.dart';
import '../../insight/ui/export_sheet.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/transaction_repository.dart';
import '../state/transaction_table.dart';

class TransactionsScreen extends ConsumerWidget {
  const TransactionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(transactionViewProvider);
    final page = ref.watch(transactionPageProvider(view));
    final exportUnavailable = ref.watch(
      offlineUnavailableProvider(OfflineFeature.dataSetExport),
    );

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Transactions'),
          actions: [
            // Offline, the core renders no export file: the control stays,
            // disabled, and says why.
            IconButton(
              key: const Key('transactions.export'),
              tooltip: exportUnavailable == null
                  ? 'Export'
                  : notAvailableOffline(exportUnavailable),
              icon: const Icon(Icons.download_outlined),
              onPressed: exportUnavailable != null
                  ? null
                  : () => unawaited(
                      showExportSheet(
                        context,
                        ref,
                        recordSet: 'transactions',
                        // UC-39: the current view's data, so the grid's own
                        // columns, as the export's table names them.
                        columns: transactionExportColumns,
                        // FR-EX-03: the view's own filters, described as the
                        // user reads them, so step 2 can state what the file
                        // will hold.
                        filters: describeFilters(view),
                        // AF-01 is decided here: an empty view has nothing to
                        // export, and the sheet says so instead of offering a
                        // button.
                        hasData: switch (page) {
                          AsyncData(value: final value) => !value.isEmpty,
                          _ => false,
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('transactions.record'),
        onPressed: () => context.go(Routes.recordTransaction),
        icon: const Icon(Icons.add),
        label: const Text('Record'),
      ),
      // The pager lives here rather than at the bottom of the body so the
      // floating action button cannot sit on top of it. A "next page" control
      // hidden under a "record" button is one mis-tap away from the wrong
      // screen, and `Scaffold` already knows how to keep the two apart.
      bottomNavigationBar: switch (page) {
        AsyncData(value: final value) when !value.isEmpty => _Pagination(
          page: value,
        ),
        _ => null,
      },
      body: Column(
        // Stretched, so the filters start on the keyline rather than centred.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Filters(view: view),
          const Divider(height: 1),
          Expanded(
            child: page.when(
              loading: () => const Center(
                key: Key('transactions.loading'),
                child: CircularProgressIndicator(),
              ),
              error: (error, _) => _Failed(error: error, view: view),
              data: (value) => value.isEmpty
                  ? _Empty(view: view)
                  : _Grid(page: value, view: view),
            ),
          ),
        ],
      ),
    );
  }
}

/// The widest a filter's dropdown grows: half a form's width. Narrower than
/// that, two share a row, and a long choice wraps inside its dropdown rather
/// than pushing it past the window.
const double _filterMax = BifrostSizes.formMax / 2;

/// Step 3. Every control writes a new view, and a new view is a new request.
class _Filters extends ConsumerWidget {
  const _Filters({required this.view});

  final TransactionView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(transactionViewProvider.notifier);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    final dates = DateFormat.yMMMd(locale);

    // Whatever has loaded. A filter briefly short of one option beats a bar
    // that refuses to appear until two reads finish.
    final accounts = switch (ref.watch(selectableAccountsProvider)) {
      AsyncData(:final value) => value,
      _ => const <FinancialAccount>[],
    };
    final categories = switch (ref.watch(categoryTreeProvider)) {
      AsyncData(:final value) =>
        value.all.where((category) => !category.isDeleted).toList(),
      _ => const <Category>[],
    };

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.bifrostPageInset,
        vertical: BifrostSpace.s12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              // Two dropdowns to a row at a phone's width as well.
              final filterWidth = math.min(
                _filterMax,
                (constraints.maxWidth - BifrostSpace.s8) / 2,
              );

              return Wrap(
                spacing: BifrostSpace.s8,
                runSpacing: BifrostSpace.s8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const Key('transactions.filter.dates'),
                    icon: const Icon(Icons.date_range, size: 18),
                    label: Text(
                      view.from == null && view.to == null
                          ? 'Any period'
                          : '${view.from == null ? '…' : dates.format(view.from!)}'
                                ' – '
                                '${view.to == null ? '…' : dates.format(view.to!)}',
                    ),
                    onPressed: () async {
                      final range = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (range != null) {
                        controller.filter(
                          view.copyWith(from: range.start, to: range.end),
                        );
                      }
                    },
                  ),

                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: filterWidth),
                    child: DropdownButton<String?>(
                      key: const Key('transactions.filter.account'),
                      isExpanded: true,
                      value: view.financialAccountId,
                      hint: const Text('Any account'),
                      items: [
                        const DropdownMenuItem(child: Text('Any account')),
                        for (final account in accounts)
                          DropdownMenuItem(
                            value: account.id,
                            child: Text(account.name),
                          ),
                      ],
                      onChanged: (value) => controller.filter(
                        value == null
                            ? view.copyWith(clearAccount: true)
                            : view.copyWith(financialAccountId: value),
                      ),
                    ),
                  ),

                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: filterWidth),
                    child: DropdownButton<String?>(
                      key: const Key('transactions.filter.category'),
                      isExpanded: true,
                      value: view.categoryId,
                      hint: const Text('Any category'),
                      items: [
                        const DropdownMenuItem(child: Text('Any category')),
                        for (final category in categories)
                          DropdownMenuItem(
                            value: category.id,
                            child: Text(category.name),
                          ),
                      ],
                      onChanged: (value) => controller.filter(
                        value == null
                            ? view.copyWith(clearCategory: true)
                            : view.copyWith(categoryId: value),
                      ),
                    ),
                  ),

                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: filterWidth),
                    child: DropdownButton<Direction?>(
                      key: const Key('transactions.filter.direction'),
                      isExpanded: true,
                      value: view.direction,
                      hint: const Text('Any direction'),
                      items: [
                        const DropdownMenuItem(child: Text('Any direction')),
                        for (final direction in Direction.values)
                          DropdownMenuItem(
                            value: direction,
                            child: Text(direction.label),
                          ),
                      ],
                      onChanged: (value) => controller.filter(
                        value == null
                            ? view.copyWith(clearDirection: true)
                            : view.copyWith(direction: value),
                      ),
                    ),
                  ),

                  if (view.hasFilters)
                    TextButton.icon(
                      key: const Key('transactions.filter.clear'),
                      icon: const Icon(Icons.clear, size: 18),
                      label: const Text('Clear filters'),
                      onPressed: controller.clearFilters,
                    ),
                ],
              );
            },
          ),

          // AF-01: said here, where the range was chosen, and nothing is
          // requested until it is fixed.
          if (view.hasInvalidDateRange) ...[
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
                const Expanded(
                  child: Text(
                    'The start of the range is after its end. Nothing was '
                    'requested.',
                    key: Key('transactions.filter.invalidRange'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// AF-03. A reason and a retry, and no stale page beneath it.
class _Failed extends ConsumerWidget {
  const _Failed({required this.error, required this.view});

  final Object error;
  final TransactionView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) => BifrostErrorState(
    key: const Key('transactions.failed'),
    title: '$error',
    // A date range the user can fix themselves is not worth a retry
    // button that would ask the same impossible question again.
    action: error is InvalidDateRange
        ? null
        : FilledButton(
            key: const Key('transactions.retry'),
            onPressed: () => ref.invalidate(transactionPageProvider(view)),
            child: const Text('Try again'),
          ),
  );
}

/// AF-02. Empty, and visibly not broken.
class _Empty extends ConsumerWidget {
  const _Empty({required this.view});

  final TransactionView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) => BifrostEmptyState(
    key: const Key('transactions.empty'),
    icon: Icons.search_off_outlined,
    title: view.hasFilters
        ? 'No records match these filters'
        : 'No records yet',
    message: view.hasFilters
        ? 'Nothing here matched. The filters may be narrower than you '
              'meant.'
        : 'Records you enter or import will appear here.',
    action: view.hasFilters
        ? FilledButton(
            key: const Key('transactions.empty.clear'),
            onPressed: ref.read(transactionViewProvider.notifier).clearFilters,
            child: const Text('Clear the filters'),
          )
        : null,
  );
}

/// Steps 2, 5 and 7.
class _Grid extends ConsumerWidget {
  const _Grid({required this.page, required this.view});

  final TransactionPage page;
  final TransactionView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(transactionViewProvider.notifier);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    final dates = DateFormat.yMMMd(locale);

    // AF-04 and FR-TB-08: the grid scrolls within its own bounds. The
    // horizontal scroll belongs to this box, so the page itself never moves
    // sideways however wide the columns get.
    // On the keyline: the table starts at the page's inset, its check boxes
    // first, and the inset is kept at its end when it is scrolled there.
    return Scrollbar(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: context.bifrostPageInset),
        child: SingleChildScrollView(
          // Room at the end for the record button, as the lists leave it:
          // scrolled to its end, the last row comes clear of the button.
          padding: const EdgeInsets.only(
            top: BifrostSpace.s8,
            bottom: BifrostSpace.s56 + BifrostSpace.s32,
          ),
          child: DataTable(
            key: const Key('transactions.grid'),
            checkboxHorizontalMargin: 0,
            // Tall enough for the select-all checkbox's tap target: the
            // theme's heading row (38) would cut it short on a touch screen.
            headingRowHeight: BifrostSizes.minTarget,
            sortColumnIndex: TransactionColumn.values.indexOf(view.sortBy),
            sortAscending: !view.descending,
            columns: [
              for (final column in TransactionColumn.values)
                DataColumn(
                  label: Text(column.label),
                  // Figures end-aligned, so their digits line up.
                  numeric: column == TransactionColumn.amount,
                  // Step 5: the API sorts. Tapping asks it to.
                  onSort: (_, _) => controller.sortBy(column),
                ),
            ],
            rows: [
              for (final transaction in page.items)
                DataRow(
                  key: ValueKey(transaction.id),
                  // Step 7 and FR-TB-06: opening a record leaves the view
                  // untouched, so coming back finds it as it was.
                  onSelectChanged: (_) =>
                      context.go(Routes.transactionOf(transaction.id)),
                  cells: [
                    DataCell(Text(dates.format(transaction.occurredOn))),
                    DataCell(MoneyText(transaction.amount)),
                    DataCell(Text(transaction.categoryName ?? '—')),
                    DataCell(Text(transaction.holdingName ?? '—')),
                    DataCell(
                      Text(
                        transaction.isTransfer
                            ? 'Transfer'
                            : (transaction.description ?? '—'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Step 6.
///
/// A bottom bar rather than the last row of the body, so `Scaffold` keeps the
/// floating action button clear of it. A pager sitting under a "record"
/// button is one mis-tap from the wrong screen.
class _Pagination extends ConsumerWidget {
  const _Pagination({required this.page});

  final TransactionPage page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(transactionViewProvider.notifier);

    // Flat on the page and on its inset, as `PageBar` is.
    return Material(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 1),
          SafeArea(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.bifrostPageInset,
                vertical: BifrostSpace.s8,
              ),
              child: Row(
                children: [
                  Text(
                    '${page.totalItems} '
                    '${page.totalItems == 1 ? 'record' : 'records'}',
                    key: const Key('transactions.total'),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const Key('transactions.previous'),
                    icon: const Icon(Icons.chevron_left),
                    onPressed: page.hasPrevious
                        ? () => controller.goToPage(page.pageNumber - 1)
                        : null,
                  ),
                  Text(
                    // The page the API answered with, which after AF-05 is not
                    // always the page that was asked for.
                    'Page ${page.pageNumber} of ${page.totalPages}',
                    key: const Key('transactions.pageNumber'),
                  ),
                  IconButton(
                    key: const Key('transactions.next'),
                    icon: const Icon(Icons.chevron_right),
                    onPressed: page.hasNext
                        ? () => controller.goToPage(page.pageNumber + 1)
                        : null,
                  ),
                  // Room for the floating action button, which Scaffold parks
                  // just above this bar at its trailing edge.
                  const SizedBox(width: BifrostSpace.s8),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
