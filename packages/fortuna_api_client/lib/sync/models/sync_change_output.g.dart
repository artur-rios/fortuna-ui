// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_change_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncChangeOutput _$SyncChangeOutputFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const [
      'id',
      'kind',
      'record',
      'resource',
      'sequence',
      'version',
    ],
    disallowNullValues: const ['id', 'sequence', 'version'],
  );
  return SyncChangeOutput(
    id: json['id'] as String?,
    kind: json['kind'] as String?,
    record: json['record'] as Map<String, dynamic>?,
    resource: json['resource'] as String?,
    sequence: SyncChangeOutput._read_sequence(json['sequence']),
    version: SyncChangeOutput._read_version(json['version']),
  );
}

Map<String, dynamic> _$SyncChangeOutputToJson(SyncChangeOutput instance) =>
    <String, dynamic>{
      'id': ?instance.id,
      'kind': ?instance.kind,
      'record': ?instance.record,
      'resource': ?instance.resource,
      'sequence': ?SyncChangeOutput._write_sequence(instance.sequence),
      'version': ?SyncChangeOutput._write_version(instance.version),
    };
