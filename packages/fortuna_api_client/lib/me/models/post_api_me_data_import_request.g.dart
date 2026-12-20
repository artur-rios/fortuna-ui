// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'post_api_me_data_import_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PostApiMeDataImportRequest _$PostApiMeDataImportRequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, disallowNullValues: const ['Archive', 'Mode']);
  return PostApiMeDataImportRequest(
    archive: json['Archive'] as String?,
    mode: json['Mode'] as String?,
    additionalProperties:
        PostApiMeDataImportRequest._extras(json, 'additionalProperties') == null
        ? const {}
        : PostApiMeDataImportRequest._readExtras(
            PostApiMeDataImportRequest._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$PostApiMeDataImportRequestToJson(
  PostApiMeDataImportRequest instance,
) => <String, dynamic>{'Archive': ?instance.archive, 'Mode': ?instance.mode};
