// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'request_personal_data_import_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RequestPersonalDataImportCommandOutputDataOutput$Response
_$RequestPersonalDataImportCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return RequestPersonalDataImportCommandOutputDataOutput$Response(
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
    success: json['success'] as bool?,
    timestamp:
        RequestPersonalDataImportCommandOutputDataOutput$Response._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$RequestPersonalDataImportCommandOutputDataOutput$ResponseToJson(
  RequestPersonalDataImportCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?RequestPersonalDataImportCommandOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
