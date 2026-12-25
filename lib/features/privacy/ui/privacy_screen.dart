/// Consents, and who controls the data (UC-42).
///
/// The controller line at the top is not decoration. On a shared instance
/// somebody else is responsible for this data and there is a notice and a
/// rights route to point at; self-hosted or offline, the user is responsible
/// and inventing an operator would be a lie (`FR-PR-09`, `FR-PR-10`, `AF-05`).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/session/session.dart';
import '../../../core/web/storage_safety.dart';
import '../../data_safety/ui/storage_status_section.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/consent_repository.dart';
import '../state/consent_controller.dart';
import '../state/erasure_controller.dart';
import '../state/personal_export_controller.dart';

class PrivacyScreen extends ConsumerStatefulWidget {
  const PrivacyScreen({super.key});

  @override
  ConsumerState<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends ConsumerState<PrivacyScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(consentControllerProvider.notifier).load());
    });
  }

  /// Step 4: the disclosure, before anything is recorded.
  Future<void> _askFor(Consent consent) async {
    final controller = ref.read(consentControllerProvider.notifier);

    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(consent.label),
        content: Text(
          'Giving this consent lets Fortuna send the data this feature needs '
          'to an external service on your behalf. Nothing is sent until you '
          'agree, and you can withdraw it at any time.\n\n'
          'Version ${consent.currentVersion ?? 'unknown'}.',
        ),
        actions: [
          TextButton(
            key: const Key('privacy.decline'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const Key('privacy.agree'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('I agree'),
          ),
        ],
      ),
    );

    if (agreed ?? false) {
      await controller.grant(
        purpose: consent.purpose,
        version: consent.currentVersion ?? '',
      );
    } else {
      // AF-04. Nothing recorded, and the feature stays unavailable with the
      // reason said out loud.
      controller.decline(consent.purpose);
    }
  }

  /// Step 5: name what withdrawing revokes, before confirming it.
  Future<void> _withdraw(Consent consent) async {
    final controller = ref.read(consentControllerProvider.notifier);
    final consequences = await controller.consequencesOfWithdrawing(
      consent.purpose,
    );

    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Withdraw this consent?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // AF-02: named, not counted. "2 connections" tells the user
            // nothing about which two.
            if (consequences.revokesConnections) ...[
              const Text('These connections will be revoked:'),
              const SizedBox(height: BifrostSpace.s8),
              for (final connection in consequences.connections)
                Text(
                  '• ${connection.externalReference ?? connection.id}',
                  key: Key('privacy.revoked.${connection.id}'),
                ),
              const SizedBox(height: BifrostSpace.s12),
            ] else
              const Text(
                'Any connections that depend on this consent will be revoked.',
              ),
            const Text(
              'Data already imported stays where it is. Withdrawing stops '
              'anything further being sent; it does not delete what you '
              'already have.',
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('privacy.cancelWithdraw'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            key: const Key('privacy.confirmWithdraw'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Withdraw'),
          ),
        ],
      ),
    );

    if (confirmed ?? false) await controller.withdraw(consent.purpose);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(consentControllerProvider);
    final mode = ref.watch(instanceConfigProvider).mode;
    final controller = DataController.forMode(mode);
    // FR-CF-13: only a browser holding the data has a status to show.
    final browserHoldsData = mode == AppMode.local && ref.watch(isWebProvider);

    return Scaffold(
      appBar: bifrostPageBar(context, AppBar(title: const Text('Privacy'))),
      // On the page's keyline, at most a reading width: a page of words
      // with a few forms in it.
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsetsDirectional.fromSTEB(
            context.bifrostPageInset,
            BifrostSpace.s16,
            math.max(
              context.bifrostPageInset,
              constraints.maxWidth -
                  context.bifrostPageInset -
                  BifrostSizes.readingMax,
            ),
            BifrostSpace.s16,
          ),
          children: [
            _Controller(controller: controller),
            if (browserHoldsData) ...[
              const SizedBox(height: BifrostSpace.s8),
              const StorageStatusSection(),
            ],
            const SizedBox(height: BifrostSpace.s24),

            Text('Consents', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: BifrostSpace.s8),

            switch (state) {
              ConsentsLoading() => const Padding(
                padding: EdgeInsets.all(BifrostSpace.s32),
                child: Center(child: CircularProgressIndicator()),
              ),

              // AF-06: reported, and nothing proceeds on an assumption.
              ConsentsUnavailable(:final reason) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Notice(
                    key: const Key('privacy.unavailable'),
                    message: reason,
                    isError: true,
                  ),
                  const SizedBox(height: BifrostSpace.s8),
                  const Text(
                    'Nothing that needs a consent will run until this can be '
                    'read.',
                  ),
                  const SizedBox(height: BifrostSpace.s16),
                  FilledButton(
                    key: const Key('privacy.retry'),
                    onPressed: () => unawaited(
                      ref.read(consentControllerProvider.notifier).load(),
                    ),
                    child: const Text('Try again'),
                  ),
                ],
              ),

              ConsentsReady(:final consents, :final notice) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (notice != null) ...[
                    _Notice(
                      key: const Key('privacy.notice'),
                      message: notice,
                      isError: false,
                    ),
                    const SizedBox(height: BifrostSpace.s12),
                  ],
                  if (consents.isEmpty)
                    Text(
                      mode == AppMode.local
                          ? 'Local mode sends nothing anywhere, so it asks for '
                                'no consents.'
                          : 'This instance asks for no consents.',
                    )
                  else
                    for (final consent in consents)
                      _ConsentTile(
                        consent: consent,
                        onGive: () => unawaited(_askFor(consent)),
                        onWithdraw: () => unawaited(_withdraw(consent)),
                      ),
                ],
              ),
            },

            const SizedBox(height: BifrostSpace.s32),
            const Divider(),
            const SizedBox(height: BifrostSpace.s16),
            const _PersonalExport(),

            const SizedBox(height: BifrostSpace.s32),
            const Divider(),
            const SizedBox(height: BifrostSpace.s16),
            const _Erasure(),
          ],
        ),
      ),
    );
  }
}

/// UC-43, on the same screen the right is exercised from.
class _PersonalExport extends ConsumerWidget {
  const _PersonalExport();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(personalExportControllerProvider);
    final controller = ref.read(personalExportControllerProvider.notifier);
    final theme = Theme.of(context);

    // Controls at most a form's width, on the keyline; the reading text
    // around them keeps the page's reading width.
    Widget formWide(Widget child) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: BifrostSizes.formMax),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Take everything', style: theme.textTheme.titleMedium),
        const SizedBox(height: BifrostSpace.s8),
        Text(
          // Step 2. Said before anything is requested, because "export" already
          // means something else in this application and the two are not
          // interchangeable.
          'This is everything the instance holds about you, in a '
          'machine-readable archive — the portability right. It is not the '
          'same as '
          'exporting a data set from the spreadsheet or chart screens, which '
          'gives you only what you asked for.',
          key: const Key('export.explanation'),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: BifrostSpace.s16),

        formWide(switch (state) {
          PersonalExportIdle() => FilledButton(
            key: const Key('export.request'),
            onPressed: () => unawaited(controller.request()),
            child: const Text('Produce my archive'),
          ),

          // AF-04: the job runs on the instance. Leaving does not cancel it.
          PersonalExportRunning(:final export) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(
                key: const Key('export.progress'),
                value: export.progress > 0 ? export.progress / 100 : null,
              ),
              const SizedBox(height: BifrostSpace.s8),
              const Text(
                'This runs on the instance. You can leave this screen and '
                'come back to it.',
                key: Key('export.keepsRunning'),
              ),
            ],
          ),

          PersonalExportReady() => FilledButton(
            key: const Key('export.save'),
            onPressed: () => unawaited(controller.save()),
            child: const Text('Save the archive'),
          ),

          // AF-02: gone before it was fetched, and a new one can be made.
          PersonalExportExpired() => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Notice(
                key: Key('export.expired'),
                message:
                    'That archive expired before it was downloaded. Nothing '
                    'is wrong with your data — the copy was just cleaned up.',
                isError: false,
              ),
              const SizedBox(height: BifrostSpace.s12),
              FilledButton(
                key: const Key('export.requestAgain'),
                onPressed: () => unawaited(controller.request()),
                child: const Text('Produce a new one'),
              ),
            ],
          ),

          // AF-01: the reason, and a retry.
          PersonalExportFailed(:final reason) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Notice(
                key: const Key('export.failed'),
                message: reason,
                isError: true,
              ),
              const SizedBox(height: BifrostSpace.s12),
              FilledButton(
                key: const Key('export.retry'),
                onPressed: () => unawaited(controller.request()),
                child: const Text('Try again'),
              ),
            ],
          ),

          // AF-03: the archive is still there; only the location was refused.
          PersonalExportSaveRefused(:final reason) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Notice(
                key: const Key('export.saveRefused'),
                message: reason,
                isError: true,
              ),
              const SizedBox(height: BifrostSpace.s8),
              const Text(
                'Your archive is still ready. Choose somewhere else.',
                key: Key('export.stillReady'),
              ),
              const SizedBox(height: BifrostSpace.s12),
              FilledButton(
                key: const Key('export.saveAgain'),
                onPressed: () => unawaited(controller.save()),
                child: const Text('Choose a location'),
              ),
            ],
          ),

          PersonalExportSaved(:final where, :final sizeBytes) => _Notice(
            key: const Key('export.saved'),
            // AF-05: a near-empty archive is a valid one, and the size says so
            // without dressing it up as a problem.
            message: 'Saved to $where ($sizeBytes bytes).',
            isError: false,
          ),
        }),
      ],
    );
  }
}

/// UC-44. Deliberately last on the screen, and deliberately unlike every
/// other confirmation in the application.
class _Erasure extends ConsumerStatefulWidget {
  const _Erasure();

  @override
  ConsumerState<_Erasure> createState() => _ErasureState();
}

class _ErasureState extends ConsumerState<_Erasure> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(erasureControllerProvider);
    final controller = ref.read(erasureControllerProvider.notifier);
    final theme = Theme.of(context);

    // Controls at most a form's width, on the keyline; the reading text
    // around them keeps the page's reading width.
    Widget formWide(Widget child) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: BifrostSizes.formMax),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A section title as the others are: the warning and the button
        // below carry the danger.
        Text('Erase this account', style: theme.textTheme.titleMedium),
        const SizedBox(height: BifrostSpace.s8),

        switch (state) {
          ErasureIdle() || ErasureRefused() => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state is ErasureRefused) ...[
                _Notice(
                  key: const Key('erasure.refused'),
                  message: state.message!,
                  isError: true,
                ),
                const SizedBox(height: BifrostSpace.s12),
              ],
              const Text(
                'This destroys the account and everything in it. It cannot be '
                'undone.',
              ),
              const SizedBox(height: BifrostSpace.s12),
              formWide(
                OutlinedButton(
                  key: const Key('erasure.begin'),
                  onPressed: () => unawaited(controller.begin()),
                  child: const Text('Erase my account'),
                ),
              ),
            ],
          ),

          // Steps 2-4. Everything the user is agreeing to, before they agree.
          ErasureConfirming(:final liveConnections) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Notice(
                key: Key('erasure.warning'),
                message:
                    'This is irreversible. It is not the deletion you can '
                    'restore a record from — nothing survives it and nobody '
                    'can put it back, including whoever runs this instance.\n\n'
                    'The audit trail is kept, as the law requires, but it will '
                    'no longer identify you.',
                isError: true,
              ),
              const SizedBox(height: BifrostSpace.s12),

              // AF-04: named, before the confirmation.
              if (liveConnections.isNotEmpty) ...[
                const Text('These connections will be revoked as part of it:'),
                const SizedBox(height: BifrostSpace.s4),
                for (final connection in liveConnections)
                  Text(
                    '• ${connection.externalReference ?? connection.id}',
                    key: Key('erasure.connection.${connection.id}'),
                  ),
                const SizedBox(height: BifrostSpace.s12),
              ],

              // Step 3: the export first, because afterwards there is nothing
              // left to export.
              const Text(
                'Take a copy first if you want one. After this there is '
                'nothing left to export.',
                key: Key('erasure.exportFirst'),
              ),
              const SizedBox(height: BifrostSpace.s16),

              // Step 4: a confirmation unlike any record deletion in this
              // application. Nobody types this by muscle memory.
              Text(
                'Type ${ErasureController.requiredWord} to confirm.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: BifrostSpace.s8),
              formWide(
                TextField(
                  key: const Key('erasure.confirmation'),
                  controller: _typed,
                  autocorrect: false,
                  decoration: const InputDecoration(),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: BifrostSpace.s12),
              formWide(
                FilledButton(
                  key: const Key('erasure.confirm'),
                  style: FilledButton.styleFrom(
                    backgroundColor: BifrostColors.of(context).error,
                    foregroundColor: BifrostColors.of(context).onError,
                  ),
                  onPressed: ErasureController.isConfirmed(_typed.text)
                      ? () => unawaited(controller.erase(_typed.text))
                      : null,
                  child: const Text('Erase everything, permanently'),
                ),
              ),
              const SizedBox(height: BifrostSpace.s8),
              formWide(
                TextButton(
                  key: const Key('erasure.cancel'),
                  onPressed: controller.cancel,
                  child: const Text('Keep my account'),
                ),
              ),
            ],
          ),

          ErasureWorking() => const Padding(
            padding: EdgeInsets.all(BifrostSpace.s24),
            child: Center(child: CircularProgressIndicator()),
          ),

          // Step 6: what went, before the session ends.
          ErasureDone(:final report) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Your account is gone',
                key: const Key('erasure.done'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: BifrostSpace.s8),
              for (final entry in report.erased.entries)
                Text('• ${entry.value} ${entry.key}'),
              if (report.revokedConnections > 0)
                Text(
                  '• ${report.revokedConnections} connection'
                  '${report.revokedConnections == 1 ? '' : 's'} revoked',
                ),
              const SizedBox(height: BifrostSpace.s16),
              formWide(
                FilledButton(
                  key: const Key('erasure.finish'),
                  onPressed: () => unawaited(controller.finish()),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        },
      ],
    );
  }
}

class _Controller extends StatelessWidget {
  const _Controller({required this.controller});

  final DataController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      key: const Key('privacy.controller'),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Who controls this data', style: theme.textTheme.titleSmall),
            const SizedBox(height: BifrostSpace.s8),
            Text(
              controller.hasOperatorNotice
                  ? 'This is a shared instance. Whoever operates it is the '
                        'data controller, and their privacy notice and rights '
                        'process apply.'
                  // AF-05. No operator, so none is implied.
                  : 'You run this instance yourself, so you are the data '
                        'controller. There is no operator involved and no '
                        'third-party privacy notice that applies.',
              style: theme.textTheme.bodyMedium,
            ),
            if (controller.hasOperatorNotice) ...[
              const SizedBox(height: BifrostSpace.s12),
              Text(
                "Ask the instance's operator for their privacy notice and for "
                'how to make a rights request. Fortuna does not publish one '
                'on their behalf.',
                key: const Key('privacy.operatorNotice'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConsentTile extends ConsumerWidget {
  const _ConsentTile({
    required this.consent,
    required this.onGive,
    required this.onWithdraw,
  });

  final Consent consent;
  final VoidCallback onGive;
  final VoidCallback onWithdraw;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dates = DateFormat.yMMMd(
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    );
    final theme = Theme.of(context);

    return Card(
      key: Key('privacy.consent.${consent.purpose}'),
      // The list's gap between one consent and the next.
      margin: const EdgeInsets.only(bottom: BifrostSpace.s12),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(consent.label, style: theme.textTheme.titleSmall),
            const SizedBox(height: BifrostSpace.s4),
            Text(
              // Step 1: the version agreed to, and when.
              switch (consent) {
                final c when c.isOutdated =>
                  'You agreed to version ${c.grantedVersion}, but version '
                      '${c.currentVersion} is now in force.',
                final c when c.isGranted =>
                  // An instant in UTC from the API; the day is the reader's.
                  'Given on ${dates.format(c.grantedAt!.toLocal())}, version '
                      '${c.grantedVersion}.',
                _ => 'Not given.',
              },
              style: theme.textTheme.bodySmall,
            ),

            // AF-01: an outdated consent does not carry over, and the screen
            // asks again rather than treating it as good enough.
            if (consent.isOutdated) ...[
              const SizedBox(height: BifrostSpace.s8),
              _Notice(
                key: Key('privacy.outdated.${consent.purpose}'),
                message:
                    'This needs a fresh decision. The old one no longer '
                    'applies.',
                isError: false,
              ),
            ],

            const SizedBox(height: BifrostSpace.s12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (consent.isGranted)
                  TextButton(
                    key: Key('privacy.withdraw.${consent.purpose}'),
                    onPressed: onWithdraw,
                    child: const Text('Withdraw'),
                  ),
                if (!consent.permits)
                  FilledButton(
                    key: Key('privacy.give.${consent.purpose}'),
                    onPressed: onGive,
                    child: Text(consent.isOutdated ? 'Review again' : 'Give'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.isError, super.key});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);
    // An error's icon in its colour on its tint; anything else in the text
    // colour on the container tone. The words are in the text colour, and
    // the icon says which as well.
    final colour = isError ? colors.error : colors.text;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: isError ? colors.tint(colors.error) : colors.container,
        borderRadius: BorderRadius.circular(BifrostRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BifrostSpace.s16,
          vertical: BifrostSpace.s12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.info_outline,
              size: BifrostSpace.s20,
              color: colour,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(message, style: TextStyle(color: colors.text)),
            ),
          ],
        ),
      ),
    );
  }
}
