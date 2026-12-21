// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_records_query_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRecordsQueryOutputDataOutput$Response
_$SyncRecordsQueryOutputDataOutput$ResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return SyncRecordsQueryOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : SyncRecordsQueryOutput.fromJson(json['data'] as Map<String, dynamic>),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp: SyncRecordsQueryOutputDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$SyncRecordsQueryOutputDataOutput$ResponseToJson(
  SyncRecordsQueryOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp': ?SyncRecordsQueryOutputDataOutput$Response._write_timestamp(
    instance.timestamp,
  ),
};
