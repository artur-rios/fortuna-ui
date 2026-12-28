/// The settings screen (UC-13).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/format/money.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/money_text.dart';
import '../../billing/data/billing_repository.dart';
import '../../billing/state/plans_controller.dart';
import '../../local_copy/state/eligibility.dart';
import '../../local_copy/ui/local_copy_texts.dart';
import '../../session/ui/sign_out_action.dart';
import '../state/currency_providers.dart';
import '../state/preferences_controller.dart';

const _localeNames = {
  'en_US': 'English (United States)',
  'en_GB': 'English (United Kingdom)',
  'en_150': 'English (Europe)',
  'pt_BR': 'Português (Brasil)',
};

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(preferencesProvider);
    final controller = ref.read(preferencesProvider.notifier);
    final currencies = ref.watch(supportedCurrenciesProvider);
    // UC-10: the owner's second factor, and not offline, where a local
    // account has none.
    final managesSecondFactor =
        ref.watch(instanceConfigProvider).mode != AppMode.local &&
        switch (ref.watch(sessionProvider)) {
          SignedIn(role: Role.accountOwner) => true,
          _ => false,
        };

    // Plans and Billing are an account owner's: an administrator holds no
    // subscription (the API refuses their checkout, and `/settings/billing`
    // sends them home).
    final session = ref.watch(sessionProvider);
    final owner = session is SignedIn && session.role == Role.accountOwner;
    final paymentsEnabled =
        ref.watch(offerProvider).value?.paymentsEnabled ?? false;

    // FR-BL-02: nothing about plans unless the instance takes payments, and
    // no entry for someone whose subscription already admits the server. In
    // local mode too: the plans of the build's instance (FR-BL-01).
    final offersPlans =
        owner &&
        paymentsEnabled &&
        !(ref.watch(ownSubscriptionProvider).value?.admitsServer ?? false);

    // FR-BL-08: Billing for an owner signed in through Heimdall (not in local
    // mode, where there is no subscription) on an instance that takes payments.
    final showsBilling =
        owner && paymentsEnabled && session.mode != AppMode.local;

    // FR-SY-01: This device where a copy may be kept, and wherever one is,
    // so that it can be returned to server only (UC-56).
    final showsDevice =
        owner &&
        (ref.watch(instanceConfigProvider).holdsLocalCopy ||
            (ref.watch(localCopyEligibilityProvider).value ?? false));

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(title: const Text('Settings'), actions: const [SignOutAction()]),
      ),
      // The keyline: the list on the page's inset, its rows flush with it,
      // and at most a form's width, as the forms' columns are.
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsetsDirectional.fromSTEB(
            context.bifrostPageInset,
            BifrostSpace.s8,
            math.max(
              context.bifrostPageInset,
              constraints.maxWidth -
                  context.bifrostPageInset -
                  BifrostSizes.formMax,
            ),
            BifrostSpace.s8,
          ),
          children: [
            if (!preferences.persisted)
              const Padding(
                padding: EdgeInsets.only(top: BifrostSpace.s8),
                child: _NotSavedNotice(),
              ),

            const _SectionHeader('Appearance'),
            RadioGroup<ThemeMode>(
              groupValue: preferences.themeMode,
              onChanged: (value) => unawaited(
                controller.setThemeMode(value ?? preferences.themeMode),
              ),
              child: Column(
                children: [
                  for (final mode in ThemeMode.values)
                    RadioListTile<ThemeMode>(
                      value: mode,
                      contentPadding: EdgeInsets.zero,
                      title: Text(switch (mode) {
                        ThemeMode.system => 'Match the system',
                        ThemeMode.light => 'Light',
                        ThemeMode.dark => 'Dark',
                      }),
                    ),
                ],
              ),
            ),

            const Divider(),
            const _SectionHeader('Language and formatting'),
            RadioGroup<Locale>(
              groupValue: preferences.locale,
              onChanged: (value) =>
                  unawaited(controller.setLocale(value ?? preferences.locale)),
              child: Column(
                children: [
                  for (final locale in SupportedLocales.all)
                    RadioListTile<Locale>(
                      value: locale,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        _localeNames[SupportedLocales.tagOf(locale)]!,
                      ),
                      subtitle: Text(SupportedLocales.tagOf(locale)),
                    ),
                ],
              ),
            ),

            const Divider(),
            const _SectionHeader('Display currency'),
            Padding(
              padding: const EdgeInsets.only(bottom: BifrostSpace.s8),
              child: Text(
                'Figures are converted by the instance, which records the rate it '
                'used. Anything it cannot convert is shown in its own currency.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            RadioGroup<String?>(
              groupValue: preferences.displayCurrency,
              onChanged: (value) =>
                  unawaited(controller.setDisplayCurrency(value)),
              child: Column(
                children: [
                  const RadioListTile<String?>(
                    value: null,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Each in its own currency'),
                  ),
                  ...currencies.maybeWhen(
                    data: (list) => [
                      for (final currency in list)
                        RadioListTile<String?>(
                          value: currency.code,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${currency.code} — ${currency.name}'),
                        ),
                    ],
                    orElse: () => const <Widget>[],
                  ),
                ],
              ),
            ),
            ...currencies.when(
              data: (_) => const <Widget>[],
              loading: () => const [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SizedBox(
                    width: BifrostSpace.s20,
                    height: BifrostSpace.s20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  title: Text('Loading currencies…'),
                ),
              ],
              // AF-03. The choice already made stands; only the list is missing.
              error: (error, _) => [
                _CurrencyListUnavailable(
                  message: error is CurrencyListUnavailable
                      ? error.message
                      : 'The currency list could not be loaded.',
                  current: preferences.displayCurrency,
                  onRetry: () => ref.invalidate(supportedCurrenciesProvider),
                ),
              ],
            ),

            if (managesSecondFactor) ...[
              const Divider(),
              const _SectionHeader('Security'),
              ListTile(
                key: const Key('settings.twoFactor'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.security_outlined),
                title: const Text('Two-factor authentication'),
                subtitle: const Text('A second step when you sign in'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push<void>(Routes.twoFactorSettings),
              ),
            ],

            if (offersPlans) ...[
              const Divider(),
              ListTile(
                key: const Key('settings.plans'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.workspace_premium_outlined),
                title: const Text('Plans'),
                subtitle: const Text(
                  'What the paid plans add, and their prices',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push<void>(Routes.plans),
              ),
            ],

            if (showsBilling) ...[
              const Divider(),
              ListTile(
                key: const Key('settings.billing'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Billing'),
                subtitle: const Text(
                  'Your subscription, its usage and payments',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push<void>(Routes.settingsBilling),
              ),
            ],

            if (showsDevice) ...[
              const Divider(),
              ListTile(
                key: const Key('settings.device'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.devices_outlined),
                title: const Text(thisDeviceTitle),
                subtitle: const Text(
                  'Server only, or a copy of your data kept on this device',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push<void>(Routes.settingsDevice),
              ),
            ],

            const Divider(),
            const _SectionHeader('Preview'),
            Padding(
              padding: const EdgeInsets.only(bottom: BifrostSpace.s24),
              child: Row(
                children: [
                  MoneyText(Money.parse('1234.5', 'USD')),
                  const SizedBox(width: BifrostSpace.s24),
                  MoneyText(Money.parse('1234.5', 'BRL').asProjected()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: BifrostSpace.s16,
      bottom: BifrostSpace.s8,
    ),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );
}

/// `AF-05`. The choice applies; it just did not reach storage.
///
/// A notice in the warning's tone: its icon in its colour, the words in the
/// text colour, on its tint.
class _NotSavedNotice extends StatelessWidget {
  const _NotSavedNotice();

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.tint(colors.warning),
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
              Icons.warning_amber_outlined,
              size: BifrostSpace.s20,
              color: colors.warning,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(
                'These choices apply now but could not be saved on this '
                'device, so they will not be remembered next time.',
                style: TextStyle(color: colors.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CurrencyListUnavailable extends StatelessWidget {
  const _CurrencyListUnavailable({
    required this.message,
    required this.current,
    required this.onRetry,
  });

  final String message;
  final String? current;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.cloud_off_outlined),
    title: Text(message),
    subtitle: Text(
      current == null
          ? 'Figures continue to show in their own currencies.'
          : 'Your choice of $current still applies.',
    ),
    trailing: TextButton(onPressed: onRetry, child: const Text('Retry')),
  );
}
