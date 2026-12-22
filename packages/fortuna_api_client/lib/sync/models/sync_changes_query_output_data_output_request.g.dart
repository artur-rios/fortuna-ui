// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_changes_query_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncChangesQueryOutputDataOutput$Request
_$SyncChangesQueryOutputDataOutput$RequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return SyncChangesQueryOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : SyncChangesQueryOutput.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: SyncChangesQueryOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$SyncChangesQueryOutputDataOutput$RequestToJson(
  SyncChangesQueryOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?SyncChangesQueryOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
