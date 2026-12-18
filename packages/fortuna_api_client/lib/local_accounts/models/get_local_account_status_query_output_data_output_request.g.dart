// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'get_local_account_status_query_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetLocalAccountStatusQueryOutputDataOutput$Request
_$GetLocalAccountStatusQueryOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return GetLocalAccountStatusQueryOutputDataOutput$Request(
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
    timestamp:
        GetLocalAccountStatusQueryOutputDataOutput$Request._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic> _$GetLocalAccountStatusQueryOutputDataOutput$RequestToJson(
  GetLocalAccountStatusQueryOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp':
      ?GetLocalAccountStatusQueryOutputDataOutput$Request._write_timestamp(
        instance.timestamp,
      ),
};
