// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_query_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ServerQueryOutput _$ServerQueryOutputFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['localCopies', 'paymentsEnabled', 'plans'],
    disallowNullValues: const ['localCopies', 'paymentsEnabled'],
  );
  return ServerQueryOutput(
    localCopies: json['localCopies'] as bool?,
    paymentsEnabled: json['paymentsEnabled'] as bool?,
    plans: (json['plans'] as List<dynamic>?)
        ?.map((e) => PlanOffer.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

Map<String, dynamic> _$ServerQueryOutputToJson(ServerQueryOutput instance) =>
    <String, dynamic>{
      'localCopies': ?instance.localCopies,
      'paymentsEnabled': ?instance.paymentsEnabled,
      'plans': ?instance.plans?.map((e) => e.toJson()).toList(),
    };
