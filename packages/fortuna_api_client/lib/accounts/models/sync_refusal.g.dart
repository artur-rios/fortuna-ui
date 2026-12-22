// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_refusal.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRefusal _$SyncRefusalFromJson(Map<String, dynamic> json) {
  $checkKeys(json, allowedKeys: const ['code']);
  return SyncRefusal(code: json['code'] as String?);
}

Map<String, dynamic> _$SyncRefusalToJson(SyncRefusal instance) =>
    <String, dynamic>{'code': ?instance.code};
