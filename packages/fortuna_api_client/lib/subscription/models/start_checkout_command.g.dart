// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'start_checkout_command.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

StartCheckoutCommand _$StartCheckoutCommandFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['period', 'plan'],
    disallowNullValues: const ['period', 'plan'],
  );
  return StartCheckoutCommand(
    period: StartCheckoutCommand._read_period(json['period']),
    plan: StartCheckoutCommand._read_plan(json['plan']),
  );
}

Map<String, dynamic> _$StartCheckoutCommandToJson(
  StartCheckoutCommand instance,
) => <String, dynamic>{
  'period': ?StartCheckoutCommand._write_period(instance.period),
  'plan': ?StartCheckoutCommand._write_plan(instance.plan),
};
