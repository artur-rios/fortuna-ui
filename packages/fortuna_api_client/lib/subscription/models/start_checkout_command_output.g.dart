// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'start_checkout_command_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

StartCheckoutCommandOutput _$StartCheckoutCommandOutputFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(json, allowedKeys: const ['checkoutUrl']);
  return StartCheckoutCommandOutput(
    checkoutUrl: json['checkoutUrl'] as String?,
  );
}

Map<String, dynamic> _$StartCheckoutCommandOutputToJson(
  StartCheckoutCommandOutput instance,
) => <String, dynamic>{'checkoutUrl': ?instance.checkoutUrl};
