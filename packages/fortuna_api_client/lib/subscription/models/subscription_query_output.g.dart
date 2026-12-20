// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'subscription_query_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SubscriptionQueryOutput _$SubscriptionQueryOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const [
      'admitsServer',
      'attachmentBytes',
      'attachmentBytesAllowed',
      'cancelsAtPeriodEnd',
      'connections',
      'connectionsAllowed',
      'currentPeriodEndsAt',
      'dataDeletesAt',
      'holdsData',
      'period',
      'plan',
      'scheduledChange',
      'source',
      'state',
    ],
    disallowNullValues: const [
      'admitsServer',
      'attachmentBytes',
      'cancelsAtPeriodEnd',
      'connections',
      'holdsData',
    ],
  );
  return SubscriptionQueryOutput(
    admitsServer: json['admitsServer'] as bool?,
    attachmentBytes: SubscriptionQueryOutput._read_attachmentBytes(
      json['attachmentBytes'],
    ),
    attachmentBytesAllowed:
        SubscriptionQueryOutput._read_attachmentBytesAllowed(
          json['attachmentBytesAllowed'],
        ),
    cancelsAtPeriodEnd: json['cancelsAtPeriodEnd'] as bool?,
    connections: SubscriptionQueryOutput._read_connections(json['connections']),
    connectionsAllowed: SubscriptionQueryOutput._read_connectionsAllowed(
      json['connectionsAllowed'],
    ),
    currentPeriodEndsAt: SubscriptionQueryOutput._read_currentPeriodEndsAt(
      json['currentPeriodEndsAt'],
    ),
    dataDeletesAt: SubscriptionQueryOutput._read_dataDeletesAt(
      json['dataDeletesAt'],
    ),
    holdsData: json['holdsData'] as bool?,
    period: SubscriptionQueryOutput._read_period(json['period']),
    plan: SubscriptionQueryOutput._read_plan(json['plan']),
    scheduledChange: json['scheduledChange'] == null
        ? null
        : ScheduledSubscriptionChange.fromJson(
            json['scheduledChange'] as Map<String, dynamic>,
          ),
    source: SubscriptionQueryOutput._read_source(json['source']),
    state: SubscriptionQueryOutput._read_state(json['state']),
  );
}

Map<String, dynamic> _$SubscriptionQueryOutputToJson(
  SubscriptionQueryOutput instance,
) => <String, dynamic>{
  'admitsServer': ?instance.admitsServer,
  'attachmentBytes': ?SubscriptionQueryOutput._write_attachmentBytes(
    instance.attachmentBytes,
  ),
  'attachmentBytesAllowed':
      ?SubscriptionQueryOutput._write_attachmentBytesAllowed(
        instance.attachmentBytesAllowed,
      ),
  'cancelsAtPeriodEnd': ?instance.cancelsAtPeriodEnd,
  'connections': ?SubscriptionQueryOutput._write_connections(
    instance.connections,
  ),
  'connectionsAllowed': ?SubscriptionQueryOutput._write_connectionsAllowed(
    instance.connectionsAllowed,
  ),
  'currentPeriodEndsAt': ?SubscriptionQueryOutput._write_currentPeriodEndsAt(
    instance.currentPeriodEndsAt,
  ),
  'dataDeletesAt': ?SubscriptionQueryOutput._write_dataDeletesAt(
    instance.dataDeletesAt,
  ),
  'holdsData': ?instance.holdsData,
  'period': ?SubscriptionQueryOutput._write_period(instance.period),
  'plan': ?SubscriptionQueryOutput._write_plan(instance.plan),
  'scheduledChange': ?instance.scheduledChange?.toJson(),
  'source': ?SubscriptionQueryOutput._write_source(instance.source),
  'state': ?SubscriptionQueryOutput._write_state(instance.state),
};
