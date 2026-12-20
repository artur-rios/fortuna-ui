// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'user_summary_output.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

UserSummaryOutput _$UserSummaryOutputFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const [
      'createdAt',
      'displayName',
      'email',
      'id',
      'subscription',
    ],
    disallowNullValues: const ['createdAt', 'id'],
  );
  return UserSummaryOutput(
    createdAt: UserSummaryOutput._read_createdAt(json['createdAt']),
    displayName: json['displayName'] as String?,
    email: json['email'] as String?,
    id: json['id'] as String?,
    subscription: json['subscription'] == null
        ? null
        : SubscriptionSummary.fromJson(
            json['subscription'] as Map<String, dynamic>,
          ),
  );
}

Map<String, dynamic> _$UserSummaryOutputToJson(UserSummaryOutput instance) =>
    <String, dynamic>{
      'createdAt': ?UserSummaryOutput._write_createdAt(instance.createdAt),
      'displayName': ?instance.displayName,
      'email': ?instance.email,
      'id': ?instance.id,
      'subscription': ?instance.subscription?.toJson(),
    };
