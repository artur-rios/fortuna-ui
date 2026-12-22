// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'subscription_query_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SubscriptionQueryOutputDataOutput$Request
_$SubscriptionQueryOutputDataOutput$RequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return SubscriptionQueryOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : SubscriptionQueryOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: SubscriptionQueryOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$SubscriptionQueryOutputDataOutput$RequestToJson(
  SubscriptionQueryOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?SubscriptionQueryOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
