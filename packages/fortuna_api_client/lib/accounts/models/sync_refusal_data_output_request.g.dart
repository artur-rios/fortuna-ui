// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_refusal_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRefusalDataOutput$Request _$SyncRefusalDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return SyncRefusalDataOutput$Request(
    data: json['data'] == null
        ? null
        : SyncRefusal.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: SyncRefusalDataOutput$Request._read_timestamp(json['timestamp']),
  );
}

Map<String, dynamic> _$SyncRefusalDataOutput$RequestToJson(
  SyncRefusalDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?SyncRefusalDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
