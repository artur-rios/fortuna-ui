// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_records_query_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRecordsQueryOutput _$SyncRecordsQueryOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['records']);
  return SyncRecordsQueryOutput(
    records: (json['records'] as List<dynamic>?)
        ?.map((e) => SyncChangeOutput.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

Map<String, dynamic> _$SyncRecordsQueryOutputToJson(
  SyncRecordsQueryOutput instance,
) => <String, dynamic>{
  'records': ?instance.records?.map((e) => e.toJson()).toList(),
};
