// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'check_invitation_code_through_api_command.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CheckInvitationCodeThroughApiCommand
_$CheckInvitationCodeThroughApiCommandFromJson(Map<String, dynamic> json) {
  $checkKeys(json, allowedKeys: const ['code']);
  return CheckInvitationCodeThroughApiCommand(code: json['code'] as String?);
}

Map<String, dynamic> _$CheckInvitationCodeThroughApiCommandToJson(
  CheckInvitationCodeThroughApiCommand instance,
) => <String, dynamic>{'code': ?instance.code};
