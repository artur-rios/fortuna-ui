// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cancel_subscription_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CancelSubscriptionCommandOutputDataOutput$Response
_$CancelSubscriptionCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return CancelSubscriptionCommandOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : CancelSubscriptionCommandOutput.fromJson(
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
        CancelSubscriptionCommandOutputDataOutput$Response._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic> _$CancelSubscriptionCommandOutputDataOutput$ResponseToJson(
  CancelSubscriptionCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?CancelSubscriptionCommandOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
