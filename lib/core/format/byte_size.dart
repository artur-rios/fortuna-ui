/// Storage sizes for people: MB below about a tenth of a gigabyte, otherwise
/// GB, with at most one decimal, per locale.
library;

import 'package:intl/intl.dart';

const _mb = 1024 * 1024;
const _gb = 1024 * _mb;

/// [bytes] as "40 MB" or "0.5 GB" for [localeTag]. A size that would round
/// to "0 GB" is given in MB instead.
String formatStorageSize(int bytes, String localeTag) {
  final number = NumberFormat('#,##0.#', localeTag);
  return bytes >= _gb ~/ 10
      ? '${number.format(bytes / _gb)} GB'
      : '${number.format(bytes / _mb)} MB';
}
