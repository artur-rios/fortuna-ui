// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'receive_billing_event_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ReceiveBillingEventCommandOutput _$ReceiveBillingEventCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['applied'],
    disallowNullValues: const ['applied'],
  );
  return ReceiveBillingEventCommandOutput(applied: json['applied'] as bool?);
}

Map<String, dynamic> _$ReceiveBillingEventCommandOutputToJson(
  ReceiveBillingEventCommandOutput instance,
) => <String, dynamic>{'applied': ?instance.applied};
