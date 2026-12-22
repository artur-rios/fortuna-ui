// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'change_plan_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ChangePlanCommandOutputDataOutput$Request
_$ChangePlanCommandOutputDataOutput$RequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return ChangePlanCommandOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : ChangePlanCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: ChangePlanCommandOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$ChangePlanCommandOutputDataOutput$RequestToJson(
  ChangePlanCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?ChangePlanCommandOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
