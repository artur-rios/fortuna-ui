// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'billing_refusal.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

BillingRefusal _$BillingRefusalFromJson(Map<String, dynamic> json) {
  $checkKeys(json, allowedKeys: const ['allowedBytes', 'code', 'storedBytes']);
  return BillingRefusal(
    allowedBytes: BillingRefusal._read_allowedBytes(json['allowedBytes']),
    code: json['code'] as String?,
    storedBytes: BillingRefusal._read_storedBytes(json['storedBytes']),
  );
}

Map<String, dynamic> _$BillingRefusalToJson(
  BillingRefusal instance,
) => <String, dynamic>{
  'allowedBytes': ?BillingRefusal._write_allowedBytes(instance.allowedBytes),
  'code': ?instance.code,
  'storedBytes': ?BillingRefusal._write_storedBytes(instance.storedBytes),
};
