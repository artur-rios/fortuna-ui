// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'remove_grant_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RemoveGrantCommandOutputDataOutput$Response
_$RemoveGrantCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return RemoveGrantCommandOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : RemoveGrantCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp: RemoveGrantCommandOutputDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$RemoveGrantCommandOutputDataOutput$ResponseToJson(
  RemoveGrantCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp': ?RemoveGrantCommandOutputDataOutput$Response._write_timestamp(
    instance.timestamp,
  ),
};
