// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'open_customer_area_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

OpenCustomerAreaCommandOutput _$OpenCustomerAreaCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['url']);
  return OpenCustomerAreaCommandOutput(url: json['url'] as String?);
}

Map<String, dynamic> _$OpenCustomerAreaCommandOutputToJson(
  OpenCustomerAreaCommandOutput instance,
) => <String, dynamic>{'url': ?instance.url};
