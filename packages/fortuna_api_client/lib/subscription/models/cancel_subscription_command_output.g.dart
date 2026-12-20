// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cancel_subscription_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CancelSubscriptionCommandOutput _$CancelSubscriptionCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['endsAt'],
    disallowNullValues: const ['endsAt'],
  );
  return CancelSubscriptionCommandOutput(
    endsAt: CancelSubscriptionCommandOutput._read_endsAt(json['endsAt']),
  );
}

Map<String, dynamic> _$CancelSubscriptionCommandOutputToJson(
  CancelSubscriptionCommandOutput instance,
) => <String, dynamic>{
  'endsAt': ?CancelSubscriptionCommandOutput._write_endsAt(instance.endsAt),
};
