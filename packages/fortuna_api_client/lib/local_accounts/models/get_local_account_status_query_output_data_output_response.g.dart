// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'get_local_account_status_query_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetLocalAccountStatusQueryOutputDataOutput$Response
_$GetLocalAccountStatusQueryOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return GetLocalAccountStatusQueryOutputDataOutput$Response(
    data: json['data'] == null
        ? null
        : GetLocalAccountStatusQueryOutput.fromJson(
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
        GetLocalAccountStatusQueryOutputDataOutput$Response._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$GetLocalAccountStatusQueryOutputDataOutput$ResponseToJson(
  GetLocalAccountStatusQueryOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?GetLocalAccountStatusQueryOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
