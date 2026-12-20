// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'grant_plan_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GrantPlanCommandOutputDataOutput$Response
_$GrantPlanCommandOutputDataOutput$ResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return GrantPlanCommandOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : GrantPlanCommandOutput.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp: GrantPlanCommandOutputDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$GrantPlanCommandOutputDataOutput$ResponseToJson(
  GrantPlanCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp': ?GrantPlanCommandOutputDataOutput$Response._write_timestamp(
    instance.timestamp,
  ),
};
