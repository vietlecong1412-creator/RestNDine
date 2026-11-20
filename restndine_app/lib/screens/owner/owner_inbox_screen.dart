import 'package:flutter/material.dart';
import '../../config/app_theme.dart';
import '../../models/owner_models.dart';
import '../../services/api_exception.dart';
import '../../services/owner_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';
import '../chat/chat_screen.dart';

/// Hộp thư của chủ quán: các cuộc trò chuyện với khách, mới nhất trước.
/// Có [placeId] thì chỉ hiện tin nhắn về quán đó.
class OwnerInboxScreen extends StatefulWidget {
  final int? placeId;
  final String? placeName;

  const OwnerInboxScreen({super.key, this.placeId, this.placeName});

  @override
  State<OwnerInboxScreen> createState() => _OwnerInboxScreenState();
}

class _OwnerInboxScreenState extends State<OwnerInboxScreen> {
  final OwnerService _service = OwnerService();
  List<OwnerConversation>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final all = await _service.getConversations();
      final shown = widget.placeId == null ? all : all.where((c) => c.placeId == widget.placeId).toList();
      if (mounted) setState(() => _items = shown);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(OwnerConversation c) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          placeId: c.placeId,
          placeName: c.placeName,
          receiverId: c.customerId,
          customerId: c.customerId,
          customerName: c.customerName,
        ),
      ),
    );
    if (mounted) _load(); // số tin chưa đọc đã đổi
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: widget.placeName == null
            ? const Text('Tin nhắn của khách')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Tin nhắn của khách'),
                  Text(widget.placeName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                ],
              ),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final items = _items;
    if (_error != null && items == null) {
      return EmptyState(
        icon: Icons.forum_outlined,
        title: 'Không tải được hộp thư',
        message: _error,
        actionLabel: 'Thử lại',
        onAction: _load,
        tint: context.colors.danger,
      );
    }
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) {
      return const EmptyState(
        icon: Icons.forum_outlined,
        title: 'Chưa có tin nhắn nào',
        message: 'Khi khách nhắn tin từ trang quán của bạn, cuộc trò chuyện sẽ hiện ở đây.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: items.length,
        separatorBuilder: (_, __) => const Divider(indent: 76),
        itemBuilder: (context, i) => _ConversationTile(
          item: items[i],
          showPlace: widget.placeId == null,
          onTap: () => _open(items[i]),
        ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final OwnerConversation item;
  final bool showPlace;
  final VoidCallback onTap;

  const _ConversationTile({required this.item, required this.showPlace, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final unread = item.unreadCount > 0;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: UserAvatar(name: item.customerName, size: 46),
      title: Row(
        children: [
          Expanded(
            child: Text(
              item.customerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleSmall!.copyWith(fontWeight: unread ? FontWeight.w800 : FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          Text(timeAgo(item.lastMessageAt), style: context.text.bodySmall),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showPlace)
            Text(
              item.placeName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall!.copyWith(color: context.scheme.primary),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${item.lastMessageMine ? 'Bạn: ' : ''}${item.lastMessage}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(
                    color: unread ? colors.textPrimary : colors.textSecondary,
                    fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (unread) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: colors.brand, borderRadius: BorderRadius.circular(AppTheme.radiusSm)),
                  child: Text(
                    '${item.unreadCount}',
                    style: context.text.labelSmall!.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
