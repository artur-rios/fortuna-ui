// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'remove_grant_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RemoveGrantCommandOutput _$RemoveGrantCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['dataDeletesAt']);
  return RemoveGrantCommandOutput(
    dataDeletesAt: RemoveGrantCommandOutput._read_dataDeletesAt(
      json['dataDeletesAt'],
    ),
  );
}

Map<String, dynamic> _$RemoveGrantCommandOutputToJson(
  RemoveGrantCommandOutput instance,
) => <String, dynamic>{
  'dataDeletesAt': ?RemoveGrantCommandOutput._write_dataDeletesAt(
    instance.dataDeletesAt,
  ),
};
