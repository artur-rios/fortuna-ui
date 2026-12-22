// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'plan_price.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PlanPrice _$PlanPriceFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['amounts', 'period'],
    disallowNullValues: const ['period'],
  );
  return PlanPrice(
    amounts: (json['amounts'] as List<dynamic>?)
        ?.map((e) => PriceAmount.fromJson(e as Map<String, dynamic>))
        .toList(),
    period: PlanPrice._read_period(json['period']),
  );
}

Map<String, dynamic> _$PlanPriceToJson(PlanPrice instance) => <String, dynamic>{
  'amounts': ?instance.amounts?.map((e) => e.toJson()).toList(),
  'period': ?PlanPrice._write_period(instance.period),
};
