// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'get_local_account_status_query_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetLocalAccountStatusQueryOutput _$GetLocalAccountStatusQueryOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['exists'],
    disallowNullValues: const ['exists'],
  );
  return GetLocalAccountStatusQueryOutput(exists: json['exists'] as bool?);
}

Map<String, dynamic> _$GetLocalAccountStatusQueryOutputToJson(
  GetLocalAccountStatusQueryOutput instance,
) => <String, dynamic>{'exists': ?instance.exists};
