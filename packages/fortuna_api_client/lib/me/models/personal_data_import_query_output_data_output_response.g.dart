// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'personal_data_import_query_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PersonalDataImportQueryOutputDataOutput$Response
_$PersonalDataImportQueryOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return PersonalDataImportQueryOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : PersonalDataImportQueryOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    success: json['success'] as bool?,
    timestamp: PersonalDataImportQueryOutputDataOutput$Response._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$PersonalDataImportQueryOutputDataOutput$ResponseToJson(
  PersonalDataImportQueryOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?PersonalDataImportQueryOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
