// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'personal_data_import_query_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PersonalDataImportQueryOutputDataOutput$Request
_$PersonalDataImportQueryOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return PersonalDataImportQueryOutputDataOutput$Request(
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
    timestamp: PersonalDataImportQueryOutputDataOutput$Request._read_timestamp(
      json['timestamp'],
    ),
  );
}

Map<String, dynamic> _$PersonalDataImportQueryOutputDataOutput$RequestToJson(
  PersonalDataImportQueryOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp':
      ?PersonalDataImportQueryOutputDataOutput$Request._write_timestamp(
        instance.timestamp,
      ),
};
