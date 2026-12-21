// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_refusal_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRefusalDataOutput$Response _$SyncRefusalDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return SyncRefusalDataOutput$Response(
    data: json['data'] == null
        ? null
        : SyncRefusal.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp: SyncRefusalDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$SyncRefusalDataOutput$ResponseToJson(
  SyncRefusalDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp': ?SyncRefusalDataOutput$Response._write_timestamp(
    instance.timestamp,
  ),
};
