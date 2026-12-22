/// What a change the server refused was, in words (UC-59, FR-SY-12; the
/// design's section 7 vocabulary).
///
/// Read from the outbox entry's method and route only: the route is the
/// concrete path the core executed, and no target is derived from it here
/// beyond the words.
library;

/// The noun of each resource, by the route's first segment after `/api`.
const _nouns = {
  'accounts': 'an account',
  'credit-cards': 'a credit card',
  'transactions': 'a transaction',
  'transfers': 'a transfer',
  'installment-plans': 'an installment purchase',
  'recurring-transactions': 'a recurring transaction',
  'investments': 'an investment',
  'budgets': 'a budget',
  'goals': 'a goal',
  'categories': 'a category',
  'tags': 'a tag',
  'counterparties': 'a counterparty',
  'attachments': 'an attachment',
};

/// The words of a route's last segment, whatever its method.
const _actions = {
  'movements': 'Recorded an investment movement',
  'valuations': 'Recorded an investment valuation',
  'reassign': "Moved a category's records",
  'merge': 'Merged counterparties',
  'close': 'Closed a card statement',
  'settle': 'Paid a card statement',
  'materialize': 'Recorded the recurring transactions due',
};

/// The change [method] on [route] made, in words; `"$method $route"` when
/// there are none for it.
String describeChange(String method, String route) {
  final verb = method.toUpperCase();
  final path = route.split('?').first;
  var segments = [
    for (final s in path.split('/'))
      if (s.isNotEmpty) s,
  ];
  if (segments.firstOrNull == 'api') segments = segments.sublist(1);
  final fallback = '$method $route';
  if (segments.isEmpty) return fallback;

  final last = segments.last;
  final length = segments.length;

  // A transaction's tags: `…/tags/{tagId}`, under a record.
  if (length >= 3 && segments[length - 2] == 'tags') {
    if (verb == 'POST') return 'Tagged a transaction';
    if (verb == 'DELETE') return 'Removed a tag from a transaction';
  }
  if (verb == 'POST' && length >= 2 && last == 'attachments') {
    return 'Attached a file to a transaction';
  }
  if (_actions[last] case final words?) return words;

  final noun = _nouns[segments.first];
  if (noun == null) return fallback;
  return switch (verb) {
    'POST' when length == 1 => 'Added $noun',
    'POST' when length == 3 && last == 'restore' => 'Restored $noun',
    'PUT' => 'Changed $noun',
    'DELETE' when length == 2 => 'Deleted $noun',
    'DELETE' when length == 3 && last == 'hard' => 'Removed $noun permanently',
    _ => fallback,
  };
}
