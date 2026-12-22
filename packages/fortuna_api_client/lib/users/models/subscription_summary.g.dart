// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'subscription_summary.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SubscriptionSummary _$SubscriptionSummaryFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['dataDeletesAt', 'endsAt', 'plan', 'source', 'state'],
    disallowNullValues: const ['plan', 'source', 'state'],
  );
  return SubscriptionSummary(
    dataDeletesAt: SubscriptionSummary._read_dataDeletesAt(
      json['dataDeletesAt'],
    ),
    endsAt: SubscriptionSummary._read_endsAt(json['endsAt']),
    plan: SubscriptionSummary._read_plan(json['plan']),
    source: SubscriptionSummary._read_source(json['source']),
    state: SubscriptionSummary._read_state(json['state']),
  );
}

Map<String, dynamic> _$SubscriptionSummaryToJson(
  SubscriptionSummary instance,
) => <String, dynamic>{
  'dataDeletesAt': ?SubscriptionSummary._write_dataDeletesAt(
    instance.dataDeletesAt,
  ),
  'endsAt': ?SubscriptionSummary._write_endsAt(instance.endsAt),
  'plan': ?SubscriptionSummary._write_plan(instance.plan),
  'source': ?SubscriptionSummary._write_source(instance.source),
  'state': ?SubscriptionSummary._write_state(instance.state),
};
