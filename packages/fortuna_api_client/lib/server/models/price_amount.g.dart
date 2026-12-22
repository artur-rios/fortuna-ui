// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'price_amount.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PriceAmount _$PriceAmountFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['amount', 'currencyCode'],
    disallowNullValues: const ['amount'],
  );
  return PriceAmount(
    amount: PriceAmount._read_amount(json['amount']),
    currencyCode: json['currencyCode'] as String?,
  );
}

Map<String, dynamic> _$PriceAmountToJson(PriceAmount instance) =>
    <String, dynamic>{
      'amount': ?PriceAmount._write_amount(instance.amount),
      'currencyCode': ?instance.currencyCode,
    };
