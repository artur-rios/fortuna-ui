// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'remove_grant_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RemoveGrantCommandOutputDataOutput$Request
_$RemoveGrantCommandOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return RemoveGrantCommandOutputDataOutput$Request(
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
    timestamp: RemoveGrantCommandOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$RemoveGrantCommandOutputDataOutput$RequestToJson(
  RemoveGrantCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?RemoveGrantCommandOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
