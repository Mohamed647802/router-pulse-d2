class SmsMessage {
  final String id;
  final String sender;
  final String body;
  final DateTime timestamp;
  final bool isUnread;

  const SmsMessage({
    required this.id,
    required this.sender,
    required this.body,
    required this.timestamp,
    this.isUnread = false,
  });

  SmsMessage copyWith({bool? isUnread}) => SmsMessage(
        id: id,
        sender: sender,
        body: body,
        timestamp: timestamp,
        isUnread: isUnread ?? this.isUnread,
      );
}
