// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'get_registration_mode_through_api_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetRegistrationModeThroughApiCommandOutput
_$GetRegistrationModeThroughApiCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    allowedKeys: const ['mode'],
    disallowNullValues: const ['mode'],
  );
  return GetRegistrationModeThroughApiCommandOutput(
    mode: GetRegistrationModeThroughApiCommandOutput._read_mode(json['mode']),
  );
}

Map<String, dynamic> _$GetRegistrationModeThroughApiCommandOutputToJson(
  GetRegistrationModeThroughApiCommandOutput instance,
) => <String, dynamic>{
  'mode': ?GetRegistrationModeThroughApiCommandOutput._write_mode(
    instance.mode,
  ),
};
