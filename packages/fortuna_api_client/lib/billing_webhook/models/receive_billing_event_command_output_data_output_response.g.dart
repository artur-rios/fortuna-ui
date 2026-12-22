// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'receive_billing_event_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ReceiveBillingEventCommandOutputDataOutput$Response
_$ReceiveBillingEventCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return ReceiveBillingEventCommandOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : ReceiveBillingEventCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp:
        ReceiveBillingEventCommandOutputDataOutput$Response._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$ReceiveBillingEventCommandOutputDataOutput$ResponseToJson(
  ReceiveBillingEventCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?ReceiveBillingEventCommandOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
