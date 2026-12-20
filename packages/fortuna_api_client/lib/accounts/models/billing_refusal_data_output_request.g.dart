// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'billing_refusal_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

BillingRefusalDataOutput$Request _$BillingRefusalDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return BillingRefusalDataOutput$Request(
    data: json['data'] == null
        ? null
        : BillingRefusal.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: BillingRefusalDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$BillingRefusalDataOutput$RequestToJson(
  BillingRefusalDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?BillingRefusalDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
