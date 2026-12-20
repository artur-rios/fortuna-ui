// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'plan_offer.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PlanOffer _$PlanOfferFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['attachmentBytes', 'connections', 'plan', 'prices'],
    disallowNullValues: const ['attachmentBytes', 'connections', 'plan'],
  );
  return PlanOffer(
    attachmentBytes: PlanOffer._read_attachmentBytes(json['attachmentBytes']),
    connections: PlanOffer._read_connections(json['connections']),
    plan: PlanOffer._read_plan(json['plan']),
    prices: (json['prices'] as List<dynamic>?)
        ?.map((e) => PlanPrice.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

Map<String, dynamic> _$PlanOfferToJson(PlanOffer instance) => <String, dynamic>{
  'attachmentBytes': ?PlanOffer._write_attachmentBytes(
    instance.attachmentBytes,
  ),
  'connections': ?PlanOffer._write_connections(instance.connections),
  'plan': ?PlanOffer._write_plan(instance.plan),
  'prices': ?instance.prices?.map((e) => e.toJson()).toList(),
};
