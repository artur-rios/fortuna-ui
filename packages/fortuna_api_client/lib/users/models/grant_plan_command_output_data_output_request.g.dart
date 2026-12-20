// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'grant_plan_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GrantPlanCommandOutputDataOutput$Request
_$GrantPlanCommandOutputDataOutput$RequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return GrantPlanCommandOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : GrantPlanCommandOutput.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: GrantPlanCommandOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$GrantPlanCommandOutputDataOutput$RequestToJson(
  GrantPlanCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?GrantPlanCommandOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
