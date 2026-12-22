// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'personal_data_import_query_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PersonalDataImportQueryOutput _$PersonalDataImportQueryOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const [
      'counts',
      'createdAt',
      'expiresAt',
      'jobId',
      'mode',
      'reason',
      'status',
      'updatedAt',
    ],
    disallowNullValues: const ['createdAt', 'jobId', 'status', 'updatedAt'],
  );
  return PersonalDataImportQueryOutput(
    counts: PersonalDataImportQueryOutput._read_counts(json['counts']),
    createdAt: PersonalDataImportQueryOutput._read_createdAt(json['createdAt']),
    expiresAt: PersonalDataImportQueryOutput._read_expiresAt(json['expiresAt']),
    jobId: json['jobId'] as String?,
    mode: json['mode'] as String?,
    reason: json['reason'] as String?,
    status: PersonalDataImportQueryOutput._read_status(json['status']),
    updatedAt: PersonalDataImportQueryOutput._read_updatedAt(json['updatedAt']),
  );
}

Map<String, dynamic> _$PersonalDataImportQueryOutputToJson(
  PersonalDataImportQueryOutput instance,
) => <String, dynamic>{
  'counts': ?PersonalDataImportQueryOutput._write_counts(instance.counts),
  'createdAt': ?PersonalDataImportQueryOutput._write_createdAt(
    instance.createdAt,
  ),
  'expiresAt': ?PersonalDataImportQueryOutput._write_expiresAt(
    instance.expiresAt,
  ),
  'jobId': ?instance.jobId,
  'mode': ?instance.mode,
  'reason': ?instance.reason,
  'status': ?PersonalDataImportQueryOutput._write_status(instance.status),
  'updatedAt': ?PersonalDataImportQueryOutput._write_updatedAt(
    instance.updatedAt,
  ),
};
