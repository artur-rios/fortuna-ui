// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_records_query_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRecordsQueryOutputDataOutput$Request
_$SyncRecordsQueryOutputDataOutput$RequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return SyncRecordsQueryOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : SyncRecordsQueryOutput.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp: SyncRecordsQueryOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$SyncRecordsQueryOutputDataOutput$RequestToJson(
  SyncRecordsQueryOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp': ?SyncRecordsQueryOutputDataOutput$Request._write_timestamp(
    instance.timestamp,
  ),
};
