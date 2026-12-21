// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_changes_query_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncChangesQueryOutput _$SyncChangesQueryOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['changes', 'cursor', 'hasMore', 'rates'],
    disallowNullValues: const ['hasMore'],
  );
  return SyncChangesQueryOutput(
    changes: (json['changes'] as List<dynamic>?)
        ?.map((e) => SyncChangeOutput.fromJson(e as Map<String, dynamic>))
        .toList(),
    cursor: json['cursor'] as String?,
    hasMore: json['hasMore'] as bool?,
    rates: (json['rates'] as List<dynamic>?)
        ?.map((e) => SyncRateOutput.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

Map<String, dynamic> _$SyncChangesQueryOutputToJson(
  SyncChangesQueryOutput instance,
) => <String, dynamic>{
  'changes': ?instance.changes?.map((e) => e.toJson()).toList(),
  'cursor': ?instance.cursor,
  'hasMore': ?instance.hasMore,
  'rates': ?instance.rates?.map((e) => e.toJson()).toList(),
};
