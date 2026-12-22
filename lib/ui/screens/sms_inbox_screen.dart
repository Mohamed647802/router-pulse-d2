import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/app_controller.dart';
import '../widgets/common_widgets.dart';

class SmsInboxScreen extends StatelessWidget {
  const SmsInboxScreen({super.key});

  void _showComposeDialog(BuildContext context, AppController ctrl) {
    final ar = ctrl.isArabic;
    final toCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'إرسال رسالة SMS من الشريحة' : 'Send SMS via Router SIM'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: toCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: ar ? 'الرقم المستلم' : 'Recipient Number',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: bodyCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: ar ? 'نص الرسالة' : 'Message Body',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ar ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (toCtrl.text.trim().isEmpty || bodyCtrl.text.trim().isEmpty) return;
              final res = await ctrl.sendSms(toCtrl.text.trim(), bodyCtrl.text.trim());
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(ar ? res.messageAr : res.messageEn)),
                );
              }
            },
            child: Text(ar ? 'إرسال' : 'Send'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final ar = ctrl.isArabic;

    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'صندوق رسائل الشريحة (SMS)' : 'Router SIM SMS Inbox'),
        actions: [
          IconButton(
            onPressed: ctrl.refreshSms,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showComposeDialog(context, ctrl),
        icon: const Icon(Icons.send_rounded),
        label: Text(ar ? 'رسالة جديدة' : 'New SMS'),
      ),
      body: ctrl.smsInbox.isEmpty
          ? Center(
              child: Text(
                ar ? 'لا توجد رسائل SMS على شريحة الراوتر' : 'No SMS messages on router SIM',
                style: const TextStyle(color: Colors.grey),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: ctrl.smsInbox.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, idx) {
                final msg = ctrl.smsInbox[idx];
                return AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            msg.isUnread
                                ? Icons.mark_email_unread_rounded
                                : Icons.sms_outlined,
                            color: msg.isUnread ? AppTheme.vodafoneCrimson : Colors.grey,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              msg.sender,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                          Text(
                            DateFormat('yyyy/MM/dd HH:mm').format(msg.timestamp),
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            onPressed: () => ctrl.deleteSms(msg.id),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(msg.body, style: const TextStyle(fontSize: 13.5, height: 1.45)),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
