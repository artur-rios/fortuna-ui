// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'get_registration_mode_through_api_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetRegistrationModeThroughApiCommandOutputDataOutput$Request
_$GetRegistrationModeThroughApiCommandOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return GetRegistrationModeThroughApiCommandOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : GetRegistrationModeThroughApiCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp:
        GetRegistrationModeThroughApiCommandOutputDataOutput$Request._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$GetRegistrationModeThroughApiCommandOutputDataOutput$RequestToJson(
  GetRegistrationModeThroughApiCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp':
      ?GetRegistrationModeThroughApiCommandOutputDataOutput$Request._write_timestamp(
        instance.timestamp,
      ),
};
