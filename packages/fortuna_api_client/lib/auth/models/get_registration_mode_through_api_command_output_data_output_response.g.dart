// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'get_registration_mode_through_api_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetRegistrationModeThroughApiCommandOutputDataOutput$Response
_$GetRegistrationModeThroughApiCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return GetRegistrationModeThroughApiCommandOutputDataOutput$Response(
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
    success: json['success'] as bool?,
    timestamp:
        GetRegistrationModeThroughApiCommandOutputDataOutput$Response._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$GetRegistrationModeThroughApiCommandOutputDataOutput$ResponseToJson(
  GetRegistrationModeThroughApiCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?GetRegistrationModeThroughApiCommandOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
