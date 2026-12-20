// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'request_personal_data_import_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RequestPersonalDataImportCommandOutput
_$RequestPersonalDataImportCommandOutputFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['jobId', 'mode', 'status'],
    disallowNullValues: const ['jobId', 'status'],
  );
  return RequestPersonalDataImportCommandOutput(
    jobId: json['jobId'] as String?,
    mode: json['mode'] as String?,
    status: RequestPersonalDataImportCommandOutput._read_status(json['status']),
  );
}

Map<String, dynamic> _$RequestPersonalDataImportCommandOutputToJson(
  RequestPersonalDataImportCommandOutput instance,
) => <String, dynamic>{
  'jobId': ?instance.jobId,
  'mode': ?instance.mode,
  'status': ?RequestPersonalDataImportCommandOutput._write_status(
    instance.status,
  ),
};
