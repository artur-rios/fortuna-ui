// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'change_plan_command.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ChangePlanCommand _$ChangePlanCommandFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['period', 'plan'],
    disallowNullValues: const ['period', 'plan'],
  );
  return ChangePlanCommand(
    period: ChangePlanCommand._read_period(json['period']),
    plan: ChangePlanCommand._read_plan(json['plan']),
  );
}

Map<String, dynamic> _$ChangePlanCommandToJson(ChangePlanCommand instance) =>
    <String, dynamic>{
      'period': ?ChangePlanCommand._write_period(instance.period),
      'plan': ?ChangePlanCommand._write_plan(instance.plan),
    };
