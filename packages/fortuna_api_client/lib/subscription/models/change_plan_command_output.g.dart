// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'change_plan_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ChangePlanCommandOutput _$ChangePlanCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['applies', 'at']);
  return ChangePlanCommandOutput(
    applies: json['applies'] as String?,
    at: ChangePlanCommandOutput._read_at(json['at']),
  );
}

Map<String, dynamic> _$ChangePlanCommandOutputToJson(
  ChangePlanCommandOutput instance,
) => <String, dynamic>{
  'applies': ?instance.applies,
  'at': ?ChangePlanCommandOutput._write_at(instance.at),
};
