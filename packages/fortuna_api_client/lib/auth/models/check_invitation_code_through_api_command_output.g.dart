// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'check_invitation_code_through_api_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CheckInvitationCodeThroughApiCommandOutput
_$CheckInvitationCodeThroughApiCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['expiresAt', 'valid'],
    disallowNullValues: const ['valid'],
  );
  return CheckInvitationCodeThroughApiCommandOutput(
    expiresAt: CheckInvitationCodeThroughApiCommandOutput._read_expiresAt(
      json['expiresAt'],
    ),
    valid: json['valid'] as bool?,
  );
}

Map<String, dynamic> _$CheckInvitationCodeThroughApiCommandOutputToJson(
  CheckInvitationCodeThroughApiCommandOutput instance,
) => <String, dynamic>{
  'expiresAt': ?CheckInvitationCodeThroughApiCommandOutput._write_expiresAt(
    instance.expiresAt,
  ),
  'valid': ?instance.valid,
};
