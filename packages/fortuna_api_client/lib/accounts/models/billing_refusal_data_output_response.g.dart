// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'billing_refusal_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

BillingRefusalDataOutput$Response _$BillingRefusalDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return BillingRefusalDataOutput$Response(
    data: json['data'] == null
        ? null
        : BillingRefusal.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp: BillingRefusalDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$BillingRefusalDataOutput$ResponseToJson(
  BillingRefusalDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp': ?BillingRefusalDataOutput$Response._write_timestamp(
    instance.timestamp,
  ),
};
