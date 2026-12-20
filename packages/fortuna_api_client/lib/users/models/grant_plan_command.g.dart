// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'grant_plan_command.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GrantPlanCommand _$GrantPlanCommandFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['plan', 'until'],
    disallowNullValues: const ['plan'],
  );
  return GrantPlanCommand(
    plan: GrantPlanCommand._read_plan(json['plan']),
    until: GrantPlanCommand._read_until(json['until']),
  );
}

Map<String, dynamic> _$GrantPlanCommandToJson(GrantPlanCommand instance) =>
    <String, dynamic>{
      'plan': ?GrantPlanCommand._write_plan(instance.plan),
      'until': ?GrantPlanCommand._write_until(instance.until),
    };
