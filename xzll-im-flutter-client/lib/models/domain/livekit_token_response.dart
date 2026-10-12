import 'package:json_annotation/json_annotation.dart';

part 'livekit_token_response.g.dart';

/// LiveKit Token 响应
@JsonSerializable()
class LiveKitTokenResponse {
  final String wsUrl;
  final String roomName;
  final String token;

  LiveKitTokenResponse({
    required this.wsUrl,
    required this.roomName,
    required this.token,
  });

  factory LiveKitTokenResponse.fromJson(Map<String, dynamic> json) =>
      _$LiveKitTokenResponseFromJson(json);
  Map<String, dynamic> toJson() => _$LiveKitTokenResponseToJson(this);
}
