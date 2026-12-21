// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_rate_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRateOutput _$SyncRateOutputFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const [
      'baseCurrency',
      'quoteCurrency',
      'rate',
      'rateDate',
      'source',
    ],
    disallowNullValues: const ['rate', 'rateDate'],
  );
  return SyncRateOutput(
    baseCurrency: json['baseCurrency'] as String?,
    quoteCurrency: json['quoteCurrency'] as String?,
    rate: json['rate'] as String?,
    rateDate: json['rateDate'] as String?,
    source: json['source'] as String?,
  );
}

Map<String, dynamic> _$SyncRateOutputToJson(SyncRateOutput instance) =>
    <String, dynamic>{
      'baseCurrency': ?instance.baseCurrency,
      'quoteCurrency': ?instance.quoteCurrency,
      'rate': ?instance.rate,
      'rateDate': ?instance.rateDate,
      'source': ?instance.source,
    };
