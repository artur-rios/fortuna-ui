// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'check_invitation_code_through_api_command_output_data_output_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CheckInvitationCodeThroughApiCommandOutputDataOutput$Request
_$CheckInvitationCodeThroughApiCommandOutputDataOutput$RequestFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'timestamp'],
    disallowNullValues: const ['timestamp'],
  );
  return CheckInvitationCodeThroughApiCommandOutputDataOutput$Request(
    data: json['data'] == null
        ? null
        : CheckInvitationCodeThroughApiCommandOutput.fromJson(
            json['data'] as Map<String, dynamic>,
          ),
    errors: (json['errors'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    messages: (json['messages'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    timestamp:
        CheckInvitationCodeThroughApiCommandOutputDataOutput$Request._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$CheckInvitationCodeThroughApiCommandOutputDataOutput$RequestToJson(
  CheckInvitationCodeThroughApiCommandOutputDataOutput$Request instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'timestamp':
      ?CheckInvitationCodeThroughApiCommandOutputDataOutput$Request._write_timestamp(
        instance.timestamp,
      ),
};
