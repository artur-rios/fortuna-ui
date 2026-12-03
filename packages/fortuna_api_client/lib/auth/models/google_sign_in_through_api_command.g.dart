// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'google_sign_in_through_api_command.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GoogleSignInThroughApiCommand _$GoogleSignInThroughApiCommandFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['idToken', 'invitationCode']);
  return GoogleSignInThroughApiCommand(
    idToken: json['idToken'] as String?,
    invitationCode: json['invitationCode'] as String?,
  );
}

Map<String, dynamic> _$GoogleSignInThroughApiCommandToJson(
  GoogleSignInThroughApiCommand instance,
) => <String, dynamic>{
  'idToken': ?instance.idToken,
  'invitationCode': ?instance.invitationCode,
};
