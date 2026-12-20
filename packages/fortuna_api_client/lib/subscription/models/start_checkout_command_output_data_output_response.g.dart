// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'start_checkout_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

StartCheckoutCommandOutputDataOutput$Response
_$StartCheckoutCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return StartCheckoutCommandOutputDataOutput$Response(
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
    success: json['success'] as bool?,
    timestamp: StartCheckoutCommandOutputDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$StartCheckoutCommandOutputDataOutput$ResponseToJson(
  StartCheckoutCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp': ?StartCheckoutCommandOutputDataOutput$Response._write_timestamp(
    instance.timestamp,
  ),
};
