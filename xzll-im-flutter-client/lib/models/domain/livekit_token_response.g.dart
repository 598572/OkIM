// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'livekit_token_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

LiveKitTokenResponse _$LiveKitTokenResponseFromJson(
  Map<String, dynamic> json,
) => LiveKitTokenResponse(
  wsUrl: json['wsUrl'] as String,
  roomName: json['roomName'] as String,
  token: json['token'] as String,
);

Map<String, dynamic> _$LiveKitTokenResponseToJson(
  LiveKitTokenResponse instance,
) => <String, dynamic>{
  'wsUrl': instance.wsUrl,
  'roomName': instance.roomName,
  'token': instance.token,
};
