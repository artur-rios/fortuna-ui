// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cancel_subscription_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CancelSubscriptionCommandOutputDataOutput$Request
_$CancelSubscriptionCommandOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return CancelSubscriptionCommandOutputDataOutput$Request(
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
    timestamp:
        CancelSubscriptionCommandOutputDataOutput$Request._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic> _$CancelSubscriptionCommandOutputDataOutput$RequestToJson(
  CancelSubscriptionCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp':
      ?CancelSubscriptionCommandOutputDataOutput$Request._write_timestamp(
        instance.timestamp,
      ),
};
