import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../engines/identity/face_identity_repository.dart';

class FaceIdentityManagementScreen extends StatefulWidget {
  const FaceIdentityManagementScreen({required this.repository, super.key});
  final FaceIdentityRepository repository;
  @override
  State<FaceIdentityManagementScreen> createState() => _FaceIdentityManagementScreenState();
}

class _FaceIdentityManagementScreenState extends State<FaceIdentityManagementScreen> {
  List<FaceIdentityRecord> _records = const [];
  bool _loading = true;
  String? _error;
  String? _busyId;

  @override
  void initState() { super.initState(); unawaited(_load()); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final records = await widget.repository.list();
      if (!mounted) return;
      setState(() { _records = records; _loading = false; });
    } catch (error) {
      if (!mounted) return;
      setState(() { _error = 'بارگذاری هویت‌ها ناموفق بود: $error'; _loading = false; });
    }
  }

  String _formatDateTime(DateTime value) {
    final date = value.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.year}/$month/$day  •  $hour:$minute';
  }

  Future<void> _rename(FaceIdentityRecord record) async {
    final controller = TextEditingController(text: record.name);
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تغییر نام هویت'),
          content: TextField(controller: controller, autofocus: true, maxLength: 40,
            decoration: const InputDecoration(labelText: 'نام نمایشی'),
            onSubmitted: (value) => Navigator.pop(dialogContext, value.trim())),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('ذخیره')),
          ],
        ),
      );
      if (name == null || name.trim().isEmpty) return;
      setState(() => _busyId = record.id);
      await widget.repository.rename(record.id, name);
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تغییر نام انجام نشد: $error')));
    } finally {
      controller.dispose();
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _delete(FaceIdentityRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف هویت ذخیره‌شده؟'),
        content: Text('الگوی بیومتریک «${record.name}» از حافظه امن این دستگاه حذف می‌شود. این کار قابل بازگشت نیست.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف دائمی')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busyId = record.id);
    try { await widget.repository.delete(record.id); await _load(); }
    catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('حذف انجام نشد: $error')));
    } finally { if (mounted) setState(() => _busyId = null); }
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف همه هویت‌ها؟'),
        content: const Text('تمام نام‌ها و الگوهای بیومتریک ذخیره‌شده از این دستگاه پاک می‌شوند.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف همه')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busyId = '__all__');
    try { await widget.repository.clear(); await _load(); }
    catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('پاک‌سازی ناموفق بود: $error')));
    } finally { if (mounted) setState(() => _busyId = null); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF090B20),
    appBar: AppBar(
      title: const Text('مدیریت هویت‌ها'),
      backgroundColor: const Color(0xFF090B20),
      actions: [
        IconButton(onPressed: _loading || _busyId != null ? null : _load, icon: const Icon(Icons.refresh), tooltip: 'به‌روزرسانی'),
        if (_records.isNotEmpty) IconButton(onPressed: _busyId == null ? _clearAll : null, icon: const Icon(Icons.delete_sweep_outlined), tooltip: 'حذف همه'),
      ],
    ),
    body: _loading ? const Center(child: CircularProgressIndicator())
      : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
      : _records.isEmpty ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.face_retouching_off, size: 52, color: Colors.white38),
          SizedBox(height: 12),
          Text('هیچ هویتی ذخیره نشده است.', style: TextStyle(color: Colors.white70)),
          SizedBox(height: 8),
          Text('ثبت هویت فقط با رضایت صریح فرد انجام می‌شود.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 12)),
        ])))
      : RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: _records.length + 1,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [Color(0xFF1A2850), Color(0xFF11182F)],
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0x3320C6C1)),
                ),
                child: Row(
                  children: [
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x2220C6C1),
                        borderRadius: BorderRadius.all(Radius.circular(14)),
                      ),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Icon(Icons.verified_user_outlined, color: Color(0xFF20C6C1), size: 25),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${_records.length} هویت ثبت‌شده', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          const Text(
                            'الگوهای چهره به‌صورت رمزگذاری‌شده و فقط روی همین دستگاه نگهداری می‌شوند.',
                            style: TextStyle(fontSize: 11, color: Colors.white70, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }
            final record = _records[index - 1];
            final busy = _busyId == record.id || _busyId == '__all__';
            return Card(
              color: const Color(0xFF151B35),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF20344A), child: Icon(Icons.face, color: Color(0xFF20C6C1))),
                title: Text(record.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('ثبت: ${_formatDateTime(record.createdAt)}\nمدل: ${record.modelVersion}', maxLines: 2, overflow: TextOverflow.ellipsis),
                isThreeLine: true,
                trailing: busy ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : PopupMenuButton<String>(
                    onSelected: (value) => value == 'rename' ? _rename(record) : _delete(record),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'rename', child: Text('تغییر نام')),
                      PopupMenuItem(value: 'delete', child: Text('حذف هویت')),
                    ],
                  ),
              ),
            );
          },
        ),
      ),
  );
}
