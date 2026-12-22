// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'request_personal_data_import_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RequestPersonalDataImportCommandOutputDataOutput$Request
_$RequestPersonalDataImportCommandOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return RequestPersonalDataImportCommandOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : RequestPersonalDataImportCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp:
        RequestPersonalDataImportCommandOutputDataOutput$Request._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$RequestPersonalDataImportCommandOutputDataOutput$RequestToJson(
  RequestPersonalDataImportCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp':
      ?RequestPersonalDataImportCommandOutputDataOutput$Request._write_timestamp(
        instance.timestamp,
      ),
};
