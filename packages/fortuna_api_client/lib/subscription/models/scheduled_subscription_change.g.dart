// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scheduled_subscription_change.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ScheduledSubscriptionChange _$ScheduledSubscriptionChangeFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['at', 'period', 'plan']);
  return ScheduledSubscriptionChange(
    at: ScheduledSubscriptionChange._read_at(json['at']),
    period: ScheduledSubscriptionChange._read_period(json['period']),
    plan: ScheduledSubscriptionChange._read_plan(json['plan']),
  );
}

Map<String, dynamic> _$ScheduledSubscriptionChangeToJson(
  ScheduledSubscriptionChange instance,
) => <String, dynamic>{
  'at': ?ScheduledSubscriptionChange._write_at(instance.at),
  'period': ?ScheduledSubscriptionChange._write_period(instance.period),
  'plan': ?ScheduledSubscriptionChange._write_plan(instance.plan),
};
