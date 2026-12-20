/// Fortuna's public pages on its documentation site (FR-BL-03), opened
/// outside the application through `ExternalPageOpener`.
library;

abstract final class PublicPages {
  static const String _base = 'https://docs.artur-rios.tech/fortuna-docs';

  static const String features = '$_base/features/';
  static const String plans = '$_base/plans/';
  static const String terms = '$_base/legal/terms/';
  static const String refundPolicy = '$_base/legal/refund-policy/';
  static const String privacy = '$_base/legal/privacy/';
}
