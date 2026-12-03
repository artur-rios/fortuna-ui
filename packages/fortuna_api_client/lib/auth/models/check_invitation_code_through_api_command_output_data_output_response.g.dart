// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'check_invitation_code_through_api_command_output_data_output_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CheckInvitationCodeThroughApiCommandOutputDataOutput$Response
_$CheckInvitationCodeThroughApiCommandOutputDataOutput$ResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['data', 'errors', 'messages', 'success', 'timestamp'],
    disallowNullValues: const ['success', 'timestamp'],
  );
  return CheckInvitationCodeThroughApiCommandOutputDataOutput$Response(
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
    success: json['success'] as bool?,
    timestamp:
        CheckInvitationCodeThroughApiCommandOutputDataOutput$Response._read_timestamp(
          json['timestamp'],
        ),
  );
}

Map<String, dynamic>
_$CheckInvitationCodeThroughApiCommandOutputDataOutput$ResponseToJson(
  CheckInvitationCodeThroughApiCommandOutputDataOutput$Response instance,
) => <String, dynamic>{
  'data': ?instance.data?.toJson(),
  'errors': ?instance.errors,
  'messages': ?instance.messages,
  'success': ?instance.success,
  'timestamp':
      ?CheckInvitationCodeThroughApiCommandOutputDataOutput$Response._write_timestamp(
        instance.timestamp,
      ),
};
