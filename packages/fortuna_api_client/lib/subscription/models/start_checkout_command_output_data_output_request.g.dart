// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'start_checkout_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

StartCheckoutCommandOutputDataOutput$Request
_$StartCheckoutCommandOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return StartCheckoutCommandOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : StartCheckoutCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: StartCheckoutCommandOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$StartCheckoutCommandOutputDataOutput$RequestToJson(
  StartCheckoutCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?StartCheckoutCommandOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
