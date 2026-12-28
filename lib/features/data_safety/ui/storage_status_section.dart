/// Whether the browser keeps Fortuna's data, and how to keep it safer
/// (FR-CF-13).
///
/// Shown in Privacy in local mode on the web, where the data lives only in
/// this browser. It says whether the browser has promised to keep the site's
/// storage and, when it has not, lets the user ask again; and it offers to
/// install Fortuna, which keeps the data safer still.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/web/install_offer.dart';
import '../../../core/web/storage_safety.dart';
import '../state/backup_reminder_state.dart';

/// The storage's status and the install offer.
class StorageStatusSection extends ConsumerStatefulWidget {
  const StorageStatusSection({super.key});

  @override
  ConsumerState<StorageStatusSection> createState() =>
      _StorageStatusSectionState();
}

class _StorageStatusSectionState extends ConsumerState<StorageStatusSection> {
  /// Whether the browser keeps the storage; `null` until it has said.
  bool? _persistent;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    // The browser may offer to install, or keep the storage, while the
    // screen is open: coming back to it reads both again.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    bool persistent;
    try {
      persistent = await ref.read(storageSafetyProvider).isStoragePersistent();
    } on Object {
      persistent = false;
    }
    if (mounted) setState(() => _persistent = persistent);
  }

  /// Asks the browser itself, within this tap: a browser may prompt, and a
  /// prompt needs the user's gesture. Not the once-per-run request, whose
  /// answer is already in.
  Future<void> _askToKeep() async {
    try {
      await ref.read(storageSafetyProvider).requestPersistentStorage();
    } on Object {
      // A refusal; the status below says so.
    }
    await _refresh();
    if (!mounted) return;
    // Kept storage is reminded about less often.
    ref.invalidate(backupReminderProvider);
  }

  Future<void> _install() async {
    try {
      await ref.read(installOfferProvider).prompt();
    } on Object {
      // Not installed; nothing else to do.
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final persistent = _persistent;
    final install = ref.watch(installOfferProvider);
    final installed = install.isInstalled;

    return Card(
      key: const Key('storage.status'),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (persistent != null) ...[
              Text(
                persistent
                    ? "Kept: this browser will not clear Fortuna's data on "
                          'its own.'
                    : "Not guaranteed: this browser may clear Fortuna's data "
                          'when space runs low.',
                key: const Key('storage.persistence'),
                style: theme.textTheme.bodyMedium,
              ),
              if (!persistent) ...[
                const SizedBox(height: BifrostSpace.s12),
                OutlinedButton(
                  key: const Key('storage.askToKeep'),
                  onPressed: () => unawaited(_askToKeep()),
                  child: const Text('Ask the browser to keep it'),
                ),
              ],
            ],
            if (!installed && install.canPrompt) ...[
              const SizedBox(height: BifrostSpace.s16),
              FilledButton(
                key: const Key('storage.install'),
                onPressed: () => unawaited(_install()),
                child: const Text('Install Fortuna'),
              ),
            ],
            if (!installed && install.isAppleMobile) ...[
              const SizedBox(height: BifrostSpace.s16),
              Text(
                'In Safari, select Share, then Add to Home Screen. Installed, '
                "Fortuna's data is safe from Safari's 7-day clean-up.",
                key: const Key('storage.installSafari'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
