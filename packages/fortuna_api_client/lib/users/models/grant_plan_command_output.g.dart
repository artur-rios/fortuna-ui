// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'grant_plan_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GrantPlanCommandOutput _$GrantPlanCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['plan', 'until'],
    disallowNullValues: const ['plan'],
  );
  return GrantPlanCommandOutput(
    plan: GrantPlanCommandOutput._read_plan(json['plan']),
    until: GrantPlanCommandOutput._read_until(json['until']),
  );
}

Map<String, dynamic> _$GrantPlanCommandOutputToJson(
  GrantPlanCommandOutput instance,
) => <String, dynamic>{
  'plan': ?GrantPlanCommandOutput._write_plan(instance.plan),
  'until': ?GrantPlanCommandOutput._write_until(instance.until),
};
