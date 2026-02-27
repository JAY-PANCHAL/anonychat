import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await LocalDb.create();
  final notifications = NotificationService();
  await notifications.init();
  final appState = AppState(db: db, notifications: notifications);
  await appState.init();
  runApp(ChatApp(appState: appState));
}

class ChatApp extends StatefulWidget {
  const ChatApp({super.key, required this.appState});

  final AppState appState;

  @override
  State<ChatApp> createState() => _ChatAppState();
}

class _ChatAppState extends State<ChatApp> {
  final _navKey = GlobalKey<NavigatorState>();
  StreamSubscription<String?>? _notifSub;

  @override
  void initState() {
    super.initState();
    _notifSub = widget.appState.notifications.onChatOpen.listen((chatId) {
      if (chatId == null || _navKey.currentContext == null) return;
      _navKey.currentState?.push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(state: widget.appState, chatId: chatId),
        ),
      );
    });
  }

  @override
  void dispose() {
    _notifSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        return ScreenUtilInit(
          designSize: const Size(390, 844),
          minTextAdapt: true,
          splitScreenMode: true,
          builder: (context, child) => MaterialApp(
            navigatorKey: _navKey,
            title: 'ANONY',
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF136F63),
                brightness: Brightness.light,
              ),
              scaffoldBackgroundColor: const Color(0xFFF2F7F8),
              useMaterial3: true,
            ),
            home: AppShell(state: widget.appState),
          ),
        );
      },
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.state});

  final AppState state;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(state: widget.state),
      ChatsScreen(state: widget.state),
      ProfileScreen(state: widget.state),
    ];
    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (v) => setState(() => _index = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.radar), label: 'Discover'),
          NavigationDestination(
            icon: Icon(Icons.forum_outlined),
            label: 'Chats',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state});

  final AppState state;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _nameCtrl = TextEditingController();

  Future<void> _openWalkieTalkie() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WalkieTalkieScreen(state: widget.state),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.state.displayName;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _openConnectionRequestDialog(DiscoveredPeer peer) async {
    final introCtrl = TextEditingController();
    XFile? picked;

    await showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setLocal) {
            return AlertDialog(
              title: Text('Connect with ${peer.name}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: introCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Intro message (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          picked == null
                              ? 'No photo attached'
                              : p.basename(picked!.path),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        onPressed: () async {
                          final img = await ImagePicker().pickImage(
                            source: ImageSource.gallery,
                            imageQuality: 75,
                          );
                          if (img != null) setLocal(() => picked = img);
                        },
                        icon: const Icon(Icons.photo),
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    Navigator.pop(context);
                    await widget.state.connectToPeer(
                      peer,
                      introMessage: introCtrl.text.trim(),
                      introPhotoPath: picked?.path,
                    );
                  },
                  child: const Text('Send Request'),
                ),
              ],
            );
          },
        );
      },
    );
    introCtrl.dispose();
  }

  Future<void> _createGroupDialog() async {
    final connected = widget.state.connectedPeers;
    if (connected.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Need at least 2 connected peers for a group.'),
        ),
      );
      return;
    }
    final titleCtrl = TextEditingController();
    final selected = <String>{};

    await showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setLocal) => AlertDialog(
            title: const Text('Create Group Chat'),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Group name'),
                  ),
                  const SizedBox(height: 8),
                  ...connected.map(
                    (p) => CheckboxListTile(
                      value: selected.contains(p.peerId),
                      onChanged: (v) {
                        setLocal(() {
                          if (v == true) {
                            selected.add(p.peerId);
                          } else {
                            selected.remove(p.peerId);
                          }
                        });
                      },
                      title: Text(p.name),
                      dense: true,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  Navigator.pop(context);
                  if (selected.length < 2) return;
                  await widget.state.createGroupChat(
                    title: titleCtrl.text.trim().isEmpty
                        ? 'Group ${Random().nextInt(900) + 100}'
                        : titleCtrl.text.trim(),
                    memberPeerIds: selected,
                  );
                },
                child: const Text('Create'),
              ),
            ],
          ),
        );
      },
    );
    titleCtrl.dispose();
  }

  Future<void> _onMenuSelected(String value) async {
    if (value == 'group') {
      await _createGroupDialog();
      return;
    }
    if (value == 'walkie') {
      await _openWalkieTalkie();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return Scaffold(
      appBar: AppBar(
        title: const Text('ANONY'),
        centerTitle: true,
        actions: [
          PopupMenuButton<String>(
            onSelected: _onMenuSelected,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'group',
                child: ListTile(
                  leading: Icon(Icons.group_add),
                  title: Text('Create Group'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'walkie',
                child: ListTile(
                  leading: Icon(Icons.wifi_tethering),
                  title: Text('Walkie-Talkie'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
            icon: const Icon(Icons.more_vert),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(16.w),
          children: [
            _brandBanner(state),
            SizedBox(height: 14.h),
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(
                labelText: 'Alias',
                border: OutlineInputBorder(),
                filled: true,
                fillColor: Colors.white,
                suffixIcon: IconButton(
                  onPressed: () =>
                      state.updateDisplayName(_nameCtrl.text.trim()),
                  icon: const Icon(Icons.save_alt),
                ),
              ),
              onSubmitted: (v) => state.updateDisplayName(v.trim()),
            ),
            SizedBox(height: 12.h),
            Card(
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _statusChip(
                          label: state.isDiscoverable
                              ? 'DISCOVERABLE ON'
                              : 'DISCOVERABLE OFF',
                          color: state.isDiscoverable
                              ? Colors.green
                              : Colors.grey,
                        ),
                        const SizedBox(width: 8),
                        if (state.discoveryBusy)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    SizedBox(height: 8.h),
                    Text(
                      state.discoveryStatusMessage,
                      style: const TextStyle(fontSize: 13),
                    ),
                    SizedBox(height: 10.h),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: state.discoveryBusy
                              ? null
                              : () => state.toggleDiscovery(
                                  !state.isDiscoverable,
                                ),
                          icon: Icon(
                            state.isDiscoverable
                                ? Icons.stop_circle
                                : Icons.radar,
                          ),
                          label: Text(
                            state.isDiscoverable
                                ? 'Stop Discovery'
                                : 'Start Discovery',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: state.discoveryBusy
                              ? null
                              : state.refreshDiscovery,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Rescan'),
                        ),
                        FilledButton.icon(
                          onPressed: _openWalkieTalkie,
                          icon: const Icon(Icons.settings_voice),
                          label: const Text('Walkie-Talkie'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: 16.h),
            if (state.pendingInvites.isNotEmpty) ...[
              const Text(
                'Connection Requests',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              SizedBox(height: 8.h),
              ...state.pendingInvites.map(
                (invite) => Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.call_received),
                    ),
                    title: Text(invite.fromName),
                    subtitle: Text(
                      invite.message.isEmpty
                          ? 'No intro message'
                          : invite.message,
                    ),
                    trailing: Wrap(
                      spacing: 6,
                      children: [
                        TextButton(
                          onPressed: () => state.rejectInvite(invite),
                          child: const Text('Decline'),
                        ),
                        FilledButton(
                          onPressed: () => state.acceptInvite(invite),
                          child: const Text('Accept'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(height: 16.h),
            ],
            const Text(
              'Nearby Users',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            SizedBox(height: 8.h),
            if (state.nearbyPeers.isEmpty)
              const Text(
                'No devices discovered yet. Keep Wi-Fi/Bluetooth + Location ON and tap Rescan.',
              ),
            ...state.nearbyPeers.map(
              (peer) => Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person_search)),
                  title: Text(peer.name),
                  subtitle: Text(peer.endpointId),
                  trailing: state.isPeerConnected(peer)
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDBF5E8),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Connected',
                            style: TextStyle(
                              color: Color(0xFF137A4A),
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        )
                      : FilledButton.tonal(
                          onPressed: () => _openConnectionRequestDialog(peer),
                          child: const Text('Connect'),
                        ),
                ),
              ),
            ),
            SizedBox(height: 16.h),
            const Text(
              'Connected',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            ...state.connectedPeers.map(
              (peer) => ListTile(
                leading: const CircleAvatar(
                  radius: 9,
                  backgroundColor: Colors.green,
                  child: Icon(Icons.check, color: Colors.white, size: 12),
                ),
                title: Text(peer.name),
                subtitle: Text('Connected to chat'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _brandBanner(AppState state) {
    return Container(
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF136F63), Color(0xFF1A9E8A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16.r),
      ),
      child: Row(
        children: [
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18.r),
            ),
            child: Container(
              margin: EdgeInsets.all(6.w),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF136F63), Color(0xFF1A9E8A)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(14.r),
              ),
              child: Center(
                child: Text(
                  'AN',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20.sp,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ANONY',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 26.sp,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.8,
                  ),
                ),
                SizedBox(height: 2.h),
                Text(
                  'Offline nearby chat for ${state.displayName}',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusChip({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999.r),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11.sp,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class ChatsScreen extends StatelessWidget {
  const ChatsScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chats')),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(16.w),
          children: [
            Container(
              padding: EdgeInsets.all(14.w),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF136F63), Color(0xFF1A9E8A)],
                ),
                borderRadius: BorderRadius.circular(16.r),
              ),
              child: Row(
                children: [
                  const Icon(Icons.forum_rounded, color: Colors.white),
                  SizedBox(width: 10.w),
                  Text(
                    '${state.chats.length} active chat(s)',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${state.connectedPeers.length} online',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            SizedBox(height: 14.h),
            if (state.chats.isEmpty)
              Container(
                padding: EdgeInsets.all(22.w),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16.r),
                  border: Border.all(color: const Color(0xFFDCE6F0)),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.chat_bubble_outline,
                      size: 42,
                      color: Color(0xFF1A9E8A),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'No chats yet',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Connect with nearby users from Discover tab to start chatting.',
                    ),
                  ],
                ),
              ),
            ...state.chats.map(
              (c) => Container(
                margin: EdgeInsets.only(bottom: 10.h),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16.r),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 10,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: ListTile(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12.w,
                    vertical: 8.h,
                  ),
                  leading: CircleAvatar(
                    backgroundColor: c.isGroup
                        ? const Color(0xFFE6F4FF)
                        : const Color(0xFFEAF8F6),
                    child: Icon(
                      c.isGroup
                          ? Icons.groups_2_outlined
                          : Icons.person_outline,
                      color: c.isGroup
                          ? const Color(0xFF2B7CD3)
                          : const Color(0xFF0F9D8A),
                    ),
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      Text(
                        _chatTimeLabel(c.updatedAt),
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      c.lastMessagePreview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      IconButton(
                        tooltip: 'Set Widget Target',
                        onPressed: () async {
                          await state.setWidgetPingTarget(c);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Widget target set to ${c.title}',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.widgets_outlined),
                      ),
                      IconButton(
                        tooltip: 'Ping',
                        onPressed: () => state.sendPing(c.id),
                        icon: const Icon(Icons.notifications_active_outlined),
                      ),
                      IconButton(
                        tooltip: 'Open',
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                ChatScreen(state: state, chatId: c.id),
                          ),
                        ),
                        icon: const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 16,
                        ),
                      ),
                    ],
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChatScreen(state: state, chatId: c.id),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _chatTimeLabel(DateTime t) {
    final now = DateTime.now();
    final sameDay =
        now.year == t.year && now.month == t.month && now.day == t.day;
    if (sameDay) {
      final hh = t.hour.toString().padLeft(2, '0');
      final mm = t.minute.toString().padLeft(2, '0');
      return '$hh:$mm';
    }
    return '${t.day}/${t.month}';
  }
}

class WalkieTalkieScreen extends StatefulWidget {
  const WalkieTalkieScreen({super.key, required this.state});

  final AppState state;

  @override
  State<WalkieTalkieScreen> createState() => _WalkieTalkieScreenState();
}

class _WalkieTalkieScreenState extends State<WalkieTalkieScreen> {
  final AudioRecorder _recorder = AudioRecorder();
  bool _isTalking = false;
  DateTime? _startedAt;
  String? _selectedChatId;
  String? _recordingPath;

  @override
  void dispose() {
    unawaited(_recorder.dispose());
    super.dispose();
  }

  List<ChatSummary> get _eligibleChats {
    final peers = widget.state.peerById;
    return widget.state.chats.where((chat) {
      return chat.memberPeerIds
          .where((id) => id != widget.state.myPeerId)
          .any((id) => peers[id]?.connected == true);
    }).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  ChatSummary? get _selectedChat {
    final id = _selectedChatId;
    if (id == null) return null;
    return widget.state.chatById(id);
  }

  int get _talkSeconds {
    final started = _startedAt;
    if (started == null) return 0;
    return DateTime.now().difference(started).inSeconds;
  }

  Future<void> _createWalkieChannel() async {
    final connected = widget.state.connectedPeers;
    if (connected.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No connected peers found.')),
      );
      return;
    }

    final titleCtrl = TextEditingController();
    final selected = <String>{};

    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('New Walkie Channel'),
          content: SizedBox(
            width: 330,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Channel name (optional)',
                  ),
                ),
                const SizedBox(height: 8),
                ...connected.map(
                  (p) => CheckboxListTile(
                    value: selected.contains(p.peerId),
                    dense: true,
                    title: Text(p.name),
                    onChanged: (v) {
                      setLocal(() {
                        if (v == true) {
                          selected.add(p.peerId);
                        } else {
                          selected.remove(p.peerId);
                        }
                      });
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (selected.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Select at least one connected user to create channel.',
                      ),
                    ),
                  );
                  return;
                }
                final title = titleCtrl.text.trim().isEmpty
                    ? 'Walkie ${Random().nextInt(900) + 100}'
                    : titleCtrl.text.trim();
                try {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Creating walkie channel...')),
                  );
                  final chat = await widget.state.createWalkieChannel(
                    title: title,
                    memberPeerIds: selected,
                  );
                  if (!context.mounted) return;
                  if (chat == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Unable to create channel right now. Try again.',
                        ),
                      ),
                    );
                    return;
                  }
                  setState(() => _selectedChatId = chat.id);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Channel ready: ${chat.title}')),
                  );
                  Navigator.pop(context);
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Channel creation failed: $e')),
                  );
                }
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
  }

  Future<void> _startTalking() async {
    final chat = _selectedChat;
    if (_isTalking || chat == null) return;
    if (!await _recorder.hasPermission()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Microphone permission is required.')),
      );
      return;
    }
    final tempDir = await getTemporaryDirectory();
    final path = p.join(
      tempDir.path,
      'walkie_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    await _recorder.start(const RecordConfig(), path: path);
    setState(() {
      _isTalking = true;
      _startedAt = DateTime.now();
      _recordingPath = path;
    });
  }

  Future<void> _stopTalking() async {
    if (!_isTalking) return;
    final chat = _selectedChat;
    final path = await _recorder.stop() ?? _recordingPath;
    setState(() {
      _isTalking = false;
      _startedAt = null;
      _recordingPath = null;
    });
    if (chat == null || path == null) return;
    try {
      await widget.state.sendMediaMessage(
        chat.id,
        filePath: path,
        mediaType: ChatMediaType.audio,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Walkie send failed: $e')));
    }
  }

  String _timeLabel(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        final channels = _eligibleChats;
        String? selectedId = _selectedChatId;
        if (selectedId == null && channels.isNotEmpty) {
          selectedId = channels.first.id;
        }
        if (selectedId != null && channels.every((c) => c.id != selectedId)) {
          selectedId = channels.isEmpty ? null : channels.first.id;
        }
        if (selectedId != _selectedChatId) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _selectedChatId = selectedId);
          });
        }
        final selectedChat = selectedId == null
            ? null
            : widget.state.chatById(selectedId);
        final onlinePeers = widget.state.connectedPeers.length;
        final audioMessages = selectedChat == null
            ? <ChatMessage>[]
            : widget.state
                  .messagesForChat(selectedChat.id)
                  .where((m) => m.type == ChatMessageType.audio)
                  .toList()
                  .reversed
                  .take(25)
                  .toList();

        return Scaffold(
          appBar: AppBar(
            title: const Text('Walkie-Talkie'),
            actions: [
              IconButton(
                tooltip: 'New Channel',
                onPressed: _createWalkieChannel,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: EdgeInsets.all(16.w),
              children: [
                Container(
                  padding: EdgeInsets.all(14.w),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0D5D78), Color(0xFF1D8BA8)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(16.r),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.settings_voice, color: Colors.white),
                      SizedBox(width: 10.w),
                      Expanded(
                        child: Text(
                          selectedChat == null
                              ? 'No active walkie channel'
                              : 'Channel: ${selectedChat.title}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '$onlinePeers online',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 12.h),
                Row(
                  children: [
                    Expanded(
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Walkie channel',
                          border: OutlineInputBorder(),
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            value: selectedId,
                            hint: const Text('Select channel'),
                            items: channels
                                .map(
                                  (c) => DropdownMenuItem<String>(
                                    value: c.id,
                                    child: Text(
                                      c.title,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: channels.isEmpty
                                ? null
                                : (v) => setState(() => _selectedChatId = v),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: 8.w),
                    FilledButton.tonalIcon(
                      onPressed: _createWalkieChannel,
                      icon: const Icon(Icons.group_add),
                      label: const Text('Create'),
                    ),
                  ],
                ),
                SizedBox(height: 16.h),
                GestureDetector(
                  onLongPressStart: (_) => _startTalking(),
                  onLongPressEnd: (_) => _stopTalking(),
                  onLongPressUp: _stopTalking,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 210.h,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: _isTalking
                            ? [const Color(0xFFE44949), const Color(0xFFFF7777)]
                            : [
                                const Color(0xFF0D5D78),
                                const Color(0xFF1D8BA8),
                              ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24.r),
                      boxShadow: [
                        BoxShadow(
                          color:
                              (_isTalking
                                      ? const Color(0xFFE44949)
                                      : const Color(0xFF1D8BA8))
                                  .withValues(alpha: 0.28),
                          blurRadius: 20.r,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isTalking ? Icons.mic : Icons.mic_none_rounded,
                            color: Colors.white,
                            size: 60.sp,
                          ),
                          SizedBox(height: 10.h),
                          Text(
                            _isTalking
                                ? 'Broadcasting... ${_talkSeconds}s'
                                : 'Hold To Talk',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 20.sp,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.3,
                            ),
                          ),
                          SizedBox(height: 4.h),
                          Text(
                            selectedChat == null
                                ? 'Create/select a channel first'
                                : 'Release to send voice to ${selectedChat.title}',
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 16.h),
                Text(
                  'Recent Voice Bursts',
                  style: TextStyle(
                    fontSize: 16.sp,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF294860),
                  ),
                ),
                SizedBox(height: 8.h),
                if (selectedChat == null)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Choose or create a walkie channel to start.',
                      ),
                    ),
                  ),
                if (selectedChat != null && audioMessages.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('No voice clips in this channel yet.'),
                    ),
                  ),
                ...audioMessages.map(
                  (m) => Card(
                    color: const Color(0xFFF9FCFF),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                m.senderPeerId == widget.state.myPeerId
                                    ? Icons.call_made_rounded
                                    : Icons.call_received_rounded,
                                size: 16,
                                color: const Color(0xFF1D8BA8),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  m.senderName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                _timeLabel(m.createdAt),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                          if (m.localPath != null)
                            AudioMessagePlayer(filePath: m.localPath!),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.state});

  final AppState state;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final TextEditingController _aliasCtrl;

  @override
  void initState() {
    super.initState();
    _aliasCtrl = TextEditingController(text: widget.state.displayName);
  }

  @override
  void dispose() {
    _aliasCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF136F63), Color(0xFF1A9E8A)],
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Container(
                      margin: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF136F63), Color(0xFF1A9E8A)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Center(
                        child: Text(
                          'AN',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ANONY',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 24,
                          ),
                        ),
                        Text(
                          s.displayName,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _aliasCtrl,
              decoration: const InputDecoration(
                labelText: 'Alias',
                border: OutlineInputBorder(),
                filled: true,
                fillColor: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => s.updateDisplayName(_aliasCtrl.text.trim()),
              icon: const Icon(Icons.save),
              label: const Text('Update Alias'),
            ),
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: Icon(
                  s.isDiscoverable ? Icons.radar : Icons.radar_outlined,
                ),
                title: const Text('Discoverability'),
                subtitle: Text(s.discoveryStatusMessage),
                trailing: Switch(
                  value: s.isDiscoverable,
                  onChanged: s.discoveryBusy
                      ? null
                      : (v) => s.toggleDiscovery(v),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: SwitchListTile(
                title: const Text('Read receipts'),
                subtitle: const Text('Show and send read status for messages.'),
                value: s.readReceiptsEnabled,
                onChanged: (v) => s.setReadReceiptsEnabled(v),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _metricCard(
                    'Peers',
                    '${s.connectedPeers.length}',
                    Icons.link,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _metricCard('Chats', '${s.chats.length}', Icons.chat),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _metricCard(
                    'Nearby',
                    '${s.nearbyPeers.length}',
                    Icons.wifi_tethering,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricCard(String label, String value, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Column(
          children: [
            Icon(icon),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            Text(label),
          ],
        ),
      ),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.state, required this.chatId});

  final AppState state;
  final String chatId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _focusNode = FocusNode();
  final AudioRecorder _recorder = AudioRecorder();
  ChatMessage? _replyTo;
  bool _emojiPanelOpen = false;
  final Set<String> _animatedMessages = {};
  bool _isRecording = false;
  bool _cancelRecording = false;
  DateTime? _recordingStartedAt;
  Timer? _waveTimer;
  List<double> _waveBars = List<double>.filled(20, 0.25);
  double _dragDx = 0;

  static const _sparkTokens = ['◉SYNC', '✶DRIFT', '⬢PULSE', '⌁ECHO', '∞LOOP'];

  @override
  void dispose() {
    _waveTimer?.cancel();
    unawaited(_recorder.dispose());
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    final shouldSend = await _confirmQueueIfOffline();
    if (!shouldSend) return;
    _msgCtrl.clear();
    await widget.state.sendTextMessage(
      widget.chatId,
      text,
      replyToId: _replyTo?.id,
    );
    setState(() => _replyTo = null);
  }

  void _setReplyTarget(ChatMessage message) {
    HapticFeedback.selectionClick();
    setState(() => _replyTo = message);
  }

  void _insertComposerText(String value) {
    final selection = _msgCtrl.selection;
    final text = _msgCtrl.text;
    final start = max(0, selection.start);
    final end = max(0, selection.end);
    final newText = text.replaceRange(start, end, value);
    final newOffset = start + value.length;
    _msgCtrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newOffset),
    );
  }

  Future<void> _sendMedia(ChatMediaType type) async {
    final picker = ImagePicker();
    String? path;
    if (type == ChatMediaType.image) {
      path = (await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
      ))?.path;
    } else if (type == ChatMediaType.video) {
      path = (await picker.pickVideo(source: ImageSource.gallery))?.path;
    } else {
      path = (await FilePicker.platform.pickFiles(
        type: FileType.any,
      ))?.files.single.path;
    }
    if (path == null) return;
    final shouldSend = await _confirmQueueIfOffline();
    if (!shouldSend) return;
    await widget.state.sendMediaMessage(
      widget.chatId,
      filePath: path,
      mediaType: type,
      replyToId: _replyTo?.id,
    );
    setState(() => _replyTo = null);
  }

  Future<void> _startRecordingGesture() async {
    if (_isRecording) return;
    if (!await _recorder.hasPermission()) return;
    final tempDir = await getTemporaryDirectory();
    final path = p.join(
      tempDir.path,
      'voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    await _recorder.start(const RecordConfig(), path: path);
    _waveTimer?.cancel();
    _waveTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || !_isRecording) return;
      setState(() {
        final shift = _waveBars.sublist(1);
        final t = DateTime.now().millisecondsSinceEpoch / 1000.0;
        final next =
            0.15 + ((sin(t * 7) + 1) / 2) * 0.8 + Random().nextDouble() * 0.1;
        _waveBars = [...shift, next.clamp(0.15, 1.0)];
      });
    });
    setState(() {
      _isRecording = true;
      _cancelRecording = false;
      _recordingStartedAt = DateTime.now();
      _dragDx = 0;
    });
  }

  void _updateRecordingGesture(double dx) {
    if (!_isRecording) return;
    setState(() {
      _dragDx = dx;
      _cancelRecording = dx < -120;
    });
  }

  Future<void> _finishRecordingGesture() async {
    if (!_isRecording) return;
    _waveTimer?.cancel();
    final saved = await _recorder.stop();
    final shouldSend = !_cancelRecording;
    setState(() {
      _isRecording = false;
      _cancelRecording = false;
      _dragDx = 0;
    });
    if (saved != null && shouldSend) {
      final allow = await _confirmQueueIfOffline();
      if (!allow) {
        setState(() => _replyTo = null);
        return;
      }
      await widget.state.sendMediaMessage(
        widget.chatId,
        filePath: saved,
        mediaType: ChatMediaType.audio,
        replyToId: _replyTo?.id,
      );
    }
    setState(() => _replyTo = null);
  }

  int get _recordingSeconds {
    final started = _recordingStartedAt;
    if (started == null) return 0;
    return DateTime.now().difference(started).inSeconds;
  }

  Future<bool> _confirmQueueIfOffline() async {
    if (widget.state.isChatConnected(widget.chatId)) return true;
    final allow = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Not connected'),
        content: const Text(
          'This chat is currently offline. Send now and queue the message for automatic delivery when reconnected?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send Anyway'),
          ),
        ],
      ),
    );
    return allow ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.state.chatById(widget.chatId);
    if (chat == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Chat not found')),
      );
    }
    final messages = widget.state.messagesForChat(chat.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(widget.state.markChatAsRead(chat.id));
    });
    final connectionLabel = widget.state.chatConnectionLabel(chat.id);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(chat.title),
            Text(
              connectionLabel,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF005B56), Color(0xFF1DAA91)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        actions: [
          IconButton(
            onPressed: () => widget.state.sendPing(chat.id),
            icon: const Icon(Icons.notifications_active_outlined),
            tooltip: 'Ping',
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'clear_now') {
                await widget.state.clearChat(chat.id);
              } else if (value == 'clear_24h') {
                await widget.state.clearChat(chat.id, olderThan24Hours: true);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'clear_now', child: Text('Clear chat now')),
              PopupMenuItem(
                value: 'clear_24h',
                child: Text('Clear messages older than 24h'),
              ),
            ],
          ),
          if (!chat.isGroup)
            IconButton(
              onPressed: () => widget.state.disconnectChat(chat.id),
              icon: const Icon(Icons.link_off),
              tooltip: 'Disconnect',
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: Stack(
          children: [
            Positioned.fill(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0xFFE9FBF8),
                      Color(0xFFD7EEF8),
                      Color(0xFFF4F3FF),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            ),
            Positioned(
              top: -40,
              right: -30,
              child: Container(
                width: 160.w,
                height: 160.w,
                decoration: BoxDecoration(
                  color: const Color(0xFF3CBFA9).withValues(alpha: 0.13),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              bottom: 120,
              left: -40,
              child: Container(
                width: 180.w,
                height: 180.w,
                decoration: BoxDecoration(
                  color: const Color(0xFF3C78BF).withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Column(
              children: [
                Expanded(
                  child: ListView.builder(
                    controller: _scrollCtrl,
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (context, i) {
                      final m = messages[messages.length - 1 - i];
                      final mine = m.senderPeerId == widget.state.myPeerId;
                      final swipeDirection = mine
                          ? DismissDirection.endToStart
                          : DismissDirection.startToEnd;
                      final reply = m.replyToId == null
                          ? null
                          : widget.state.messageById(m.replyToId!);
                      final aura = _auraForMessage(m);
                      final shouldAnimate = _animatedMessages.add(m.id);
                      return Dismissible(
                        key: ValueKey('reply_${m.id}'),
                        direction: swipeDirection,
                        dismissThresholds: const {
                          DismissDirection.startToEnd: 0.22,
                          DismissDirection.endToStart: 0.22,
                        },
                        confirmDismiss: (_) async {
                          _setReplyTarget(m);
                          return false;
                        },
                        background: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: EdgeInsets.symmetric(horizontal: 14.w),
                            padding: EdgeInsets.all(10.w),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF1D8BA8,
                              ).withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.reply_rounded,
                              color: Color(0xFF1D8BA8),
                            ),
                          ),
                        ),
                        secondaryBackground: Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: EdgeInsets.symmetric(horizontal: 14.w),
                            padding: EdgeInsets.all(10.w),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF1D8BA8,
                              ).withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.reply_rounded,
                              color: Color(0xFF1D8BA8),
                            ),
                          ),
                        ),
                        child: GestureDetector(
                          onLongPress: () => _setReplyTarget(m),
                          onDoubleTap: () async {
                            final allow = await _confirmQueueIfOffline();
                            if (!allow) return;
                            await widget.state.sendTextMessage(
                              widget.chatId,
                              '↺ ${m.textPreview}',
                              replyToId: m.id,
                            );
                          },
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: shouldAnimate ? 0 : 1, end: 1),
                            duration: const Duration(milliseconds: 350),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, child) {
                              return Opacity(
                                opacity: value,
                                child: Transform.translate(
                                  offset: Offset(0, (1 - value) * 26),
                                  child: child,
                                ),
                              );
                            },
                            child: Align(
                              alignment: mine
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                margin: EdgeInsets.symmetric(
                                  horizontal: 12.w,
                                  vertical: 6.h,
                                ),
                                padding: EdgeInsets.all(11.w),
                                constraints: BoxConstraints(maxWidth: 0.84.sw),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: mine
                                        ? [
                                            const Color(0xFF2AB59C),
                                            const Color(0xFF1D8BA8),
                                          ]
                                        : [
                                            Colors.white,
                                            const Color(0xFFF2F7FC),
                                          ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius: BorderRadius.circular(16.r),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          (mine
                                                  ? const Color(0xFF1A8C8A)
                                                  : Colors.black12)
                                              .withValues(alpha: 0.18),
                                      blurRadius: 12.r,
                                      offset: Offset(0, 6.h),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        if (!mine)
                                          Text(
                                            m.senderName,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        const Spacer(),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: aura.$2.withValues(
                                              alpha: 0.18,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                          ),
                                          child: Text(
                                            aura.$1,
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: aura.$2,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (reply != null)
                                      Container(
                                        margin: const EdgeInsets.only(
                                          top: 6,
                                          bottom: 6,
                                        ),
                                        padding: const EdgeInsets.all(9),
                                        decoration: BoxDecoration(
                                          color: mine
                                              ? Colors.white.withValues(
                                                  alpha: 0.18,
                                                )
                                              : const Color(0xFFEAF2F8),
                                          border: Border(
                                            left: BorderSide(
                                              color: mine
                                                  ? Colors.white
                                                  : const Color(0xFF1D8BA8),
                                              width: 2.2,
                                            ),
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Reply',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: mine
                                                    ? Colors.white70
                                                    : const Color(0xFF1D8BA8),
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              reply.textPreview,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: mine
                                                    ? Colors.white
                                                    : Colors.black87,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    DefaultTextStyle(
                                      style: TextStyle(
                                        color: mine
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                      child: _messageBody(m),
                                    ),
                                    if (mine &&
                                        widget.state.isQueuedMessage(m.id))
                                      Text(
                                        'Queued - will send on reconnect',
                                        style: TextStyle(
                                          fontSize: 10.sp,
                                          color: mine
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                    if (mine &&
                                        !widget.state.isQueuedMessage(m.id) &&
                                        widget.state.transferProgressForMessage(
                                              m.id,
                                            ) ==
                                            null &&
                                        widget.state.readReceiptsEnabled)
                                      Text(
                                        m.isRead ? 'Read' : 'Sent',
                                        style: TextStyle(
                                          fontSize: 10.sp,
                                          color: mine
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                    if (mine &&
                                        widget.state.transferProgressForMessage(
                                              m.id,
                                            ) !=
                                            null)
                                      Builder(
                                        builder: (_) {
                                          final p = widget.state
                                              .transferProgressForMessage(
                                                m.id,
                                              )!;
                                          final percent = p.totalBytes > 0
                                              ? ((p.sentBytes / p.totalBytes) *
                                                        100)
                                                    .clamp(0, 100)
                                                    .toStringAsFixed(0)
                                              : '0';
                                          final kbSent = (p.sentBytes / 1024)
                                              .toStringAsFixed(1);
                                          final kbTotal = (p.totalBytes / 1024)
                                              .toStringAsFixed(1);
                                          final label = p.failed
                                              ? 'Failed'
                                              : p.done
                                              ? 'Sent'
                                              : '$percent% ($kbSent/$kbTotal KB)';
                                          return Text(
                                            'Transfer: $label',
                                            style: TextStyle(
                                              fontSize: 10.sp,
                                              color: mine
                                                  ? Colors.white70
                                                  : Colors.black54,
                                            ),
                                          );
                                        },
                                      ),
                                    SizedBox(height: 3.h),
                                    Text(
                                      '${_timeLabel(m.createdAt)}  •  swipe to reply',
                                      style: TextStyle(
                                        fontSize: 10.sp,
                                        color: mine
                                            ? Colors.white70
                                            : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (_replyTo != null)
                  Container(
                    margin: EdgeInsets.only(
                      left: 10.w,
                      right: 10.w,
                      bottom: 4.h,
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: 12.w,
                      vertical: 8.h,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(14.r),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Replying to',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1D8BA8),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(_replyTo!.textPreview),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => setState(() => _replyTo = null),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                if (_isRecording)
                  Container(
                    margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _cancelRecording
                          ? const Color(0xFFFFECEC)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _cancelRecording
                            ? const Color(0xFFE25B5B)
                            : const Color(0xFFD8E2EE),
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              _cancelRecording
                                  ? Icons.delete_outline
                                  : Icons.mic,
                              color: _cancelRecording
                                  ? const Color(0xFFE25B5B)
                                  : const Color(0xFF0F9D8A),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _cancelRecording
                                  ? 'Release to cancel'
                                  : 'Recording... ${_recordingSeconds}s',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              _dragDx == 0
                                  ? 'Slide left to cancel'
                                  : '${_dragDx.toInt()} px',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 26,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: _waveBars
                                .map(
                                  (v) => Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 1,
                                      ),
                                      child: Container(
                                        height: 6 + (18 * v),
                                        decoration: BoxDecoration(
                                          color: _cancelRecording
                                              ? const Color(0xFFE25B5B)
                                              : const Color(0xFF1D8BA8),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ],
                    ),
                  ),
                SafeArea(
                  top: false,
                  child: Container(
                    margin: EdgeInsets.fromLTRB(10.w, 6.h, 10.w, 8.h),
                    padding: EdgeInsets.fromLTRB(10.w, 8.h, 10.w, 10.h),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18.r),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black12,
                          blurRadius: 12,
                          offset: Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF3F6FA),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: TextField(
                                  controller: _msgCtrl,
                                  focusNode: _focusNode,
                                  decoration: const InputDecoration(
                                    hintText: 'Message',
                                    border: InputBorder.none,
                                  ),
                                  minLines: 1,
                                  maxLines: 4,
                                  onTap: () =>
                                      setState(() => _emojiPanelOpen = false),
                                ),
                              ),
                            ),
                            SizedBox(width: 8.w),
                            FilledButton(
                              onPressed: _sendText,
                              style: FilledButton.styleFrom(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: EdgeInsets.symmetric(
                                  horizontal: 14.w,
                                  vertical: 14.h,
                                ),
                              ),
                              child: const Icon(Icons.send_rounded),
                            ),
                          ],
                        ),
                        SizedBox(height: 8.h),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              PopupMenuButton<ChatMediaType>(
                                onSelected: _sendMedia,
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: ChatMediaType.image,
                                    child: Text('Image'),
                                  ),
                                  PopupMenuItem(
                                    value: ChatMediaType.video,
                                    child: Text('Video'),
                                  ),
                                  PopupMenuItem(
                                    value: ChatMediaType.file,
                                    child: Text('File'),
                                  ),
                                ],
                                child: _actionChip(Icons.attach_file, 'Attach'),
                              ),
                              SizedBox(width: 8.w),
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  _focusNode.unfocus();
                                  setState(
                                    () => _emojiPanelOpen = !_emojiPanelOpen,
                                  );
                                },
                                child: _actionChip(
                                  _emojiPanelOpen
                                      ? Icons.keyboard
                                      : Icons.emoji_emotions_outlined,
                                  'Emoji',
                                ),
                              ),
                              SizedBox(width: 8.w),
                              PopupMenuButton<String>(
                                onSelected: (v) => _insertComposerText('$v '),
                                itemBuilder: (_) => _sparkTokens
                                    .map(
                                      (e) => PopupMenuItem<String>(
                                        value: e,
                                        child: Text(e),
                                      ),
                                    )
                                    .toList(),
                                child: _actionChip(Icons.auto_awesome, 'Spark'),
                              ),
                              SizedBox(width: 8.w),
                              SizedBox(
                                width: 175.w,
                                child: GestureDetector(
                                  onLongPressStart: (_) =>
                                      _startRecordingGesture(),
                                  onLongPressMoveUpdate: (d) =>
                                      _updateRecordingGesture(
                                        d.offsetFromOrigin.dx,
                                      ),
                                  onLongPressEnd: (_) =>
                                      _finishRecordingGesture(),
                                  onLongPressUp: _finishRecordingGesture,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 12.w,
                                      vertical: 10.h,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _isRecording
                                          ? (_cancelRecording
                                                ? const Color(0xFFE25B5B)
                                                : const Color(0xFF0F9D8A))
                                          : const Color(0xFFE8F3F1),
                                      borderRadius: BorderRadius.circular(12.r),
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.mic,
                                          color: _isRecording
                                              ? Colors.white
                                              : const Color(0xFF0F9D8A),
                                          size: 18,
                                        ),
                                        SizedBox(width: 5.w),
                                        Text(
                                          _isRecording
                                              ? 'Recording...'
                                              : 'Hold to Record',
                                          style: TextStyle(
                                            color: _isRecording
                                                ? Colors.white
                                                : const Color(0xFF0F9D8A),
                                            fontSize: 12.sp,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_emojiPanelOpen)
                  Container(
                    height: min(260.h, 320),
                    padding: EdgeInsets.all(4.w),
                    margin: EdgeInsets.fromLTRB(10.w, 0, 10.w, 8.h),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18.r),
                      border: Border.all(color: const Color(0xFFDAE7F4)),
                    ),
                    child: EmojiPicker(
                      textEditingController: _msgCtrl,
                      onBackspacePressed: () {
                        final text = _msgCtrl.text;
                        final sel = _msgCtrl.selection;
                        if (text.isEmpty || sel.baseOffset <= 0) return;
                        final start = sel.baseOffset - 1;
                        final updated = text.replaceRange(
                          start,
                          sel.baseOffset,
                          '',
                        );
                        _msgCtrl.value = TextEditingValue(
                          text: updated,
                          selection: TextSelection.collapsed(offset: start),
                        );
                      },
                      config: Config(
                        height: min(252.h, 310),
                        checkPlatformCompatibility: true,
                        emojiViewConfig: EmojiViewConfig(
                          columns: ScreenUtil().screenWidth > 700 ? 10 : 8,
                          emojiSizeMax: 28.sp,
                        ),
                        searchViewConfig: SearchViewConfig(
                          customSearchView: (config, state, showEmojiView) =>
                              CompactEmojiSearchView(
                                config,
                                state,
                                showEmojiView,
                              ),
                        ),
                        categoryViewConfig: const CategoryViewConfig(
                          indicatorColor: Color(0xFF0F9D8A),
                        ),
                        bottomActionBarConfig: const BottomActionBarConfig(
                          enabled: true,
                          buttonColor: Color(0xFF0F9D8A),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  (String, Color) _auraForMessage(ChatMessage m) {
    final key = m.textPreview.codeUnits.fold<int>(0, (p, c) => p + c) % 5;
    switch (key) {
      case 0:
        return ('CALM', const Color(0xFF0F9D8A));
      case 1:
        return ('WAVE', const Color(0xFF2B7CD3));
      case 2:
        return ('SPARK', const Color(0xFFCC7A00));
      case 3:
        return ('ECHO', const Color(0xFF8A45D2));
      default:
        return ('PULSE', const Color(0xFFE05397));
    }
  }

  Widget _actionChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F6FA),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: const Color(0xFF35506A)),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF35506A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageBody(ChatMessage m) {
    switch (m.type) {
      case ChatMessageType.text:
        return Text(m.content ?? '');
      case ChatMessageType.image:
        if (m.localPath != null) {
          return InkWell(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FullImageView(
                  path: m.localPath!,
                  title: m.fileName ?? 'Image',
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(m.localPath!),
                width: 180,
                fit: BoxFit.cover,
              ),
            ),
          );
        }
        return const Text('Image');
      case ChatMessageType.video:
        if (m.localPath == null)
          return Text('Video: ${m.fileName ?? 'attachment'}');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Video: ${m.fileName ?? 'attachment'}'),
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => FullVideoView(
                    path: m.localPath!,
                    title: m.fileName ?? 'Video',
                  ),
                ),
              ),
              child: const Text('Open full video'),
            ),
            TextButton(
              onPressed: () async {
                final saved = await widget.state.saveAttachment(m);
                if (!mounted || saved == null) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('Saved to $saved')));
              },
              child: const Text('Save video'),
            ),
          ],
        );
      case ChatMessageType.audio:
        if (m.localPath == null) return const Text('Audio');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AudioMessagePlayer(filePath: m.localPath!),
            TextButton(
              onPressed: () async {
                final saved = await widget.state.saveAttachment(m);
                if (!mounted || saved == null) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('Saved to $saved')));
              },
              child: const Text('Save audio'),
            ),
          ],
        );
      case ChatMessageType.file:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('File: ${m.fileName ?? 'attachment'}'),
            TextButton(
              onPressed: () async {
                final saved = await widget.state.saveAttachment(m);
                if (!mounted || saved == null) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('Saved to $saved')));
              },
              child: const Text('Save file'),
            ),
          ],
        );
    }
  }

  String _timeLabel(DateTime dt) {
    final yy = dt.year.toString().padLeft(4, '0');
    final mmDate = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$dd/$mmDate/$yy $hh:$min';
  }
}

class CompactEmojiSearchView extends SearchView {
  const CompactEmojiSearchView(
    super.config,
    super.state,
    super.showEmojiView, {
    super.key,
  });

  @override
  State<CompactEmojiSearchView> createState() => _CompactEmojiSearchViewState();
}

class _CompactEmojiSearchViewState
    extends SearchViewState<CompactEmojiSearchView> {
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final emojiSize = widget.config.emojiViewConfig.getEmojiSize(
          constraints.maxWidth,
        );
        final emojiBoxSize = widget.config.emojiViewConfig.getEmojiBoxSize(
          constraints.maxWidth,
        );
        final columns = widget.config.emojiViewConfig.columns;

        return Container(
          color: Colors.transparent,
          child: SafeArea(
            top: false,
            bottom: true,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(8.w, 8.h, 8.w, 6.h),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: widget.showEmojiView,
                        icon: const Icon(Icons.arrow_back_rounded),
                        color: const Color(0xFF35506A),
                      ),
                      Expanded(
                        child: Container(
                          height: 40.h,
                          padding: EdgeInsets.symmetric(horizontal: 12.w),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3F6FA),
                            borderRadius: BorderRadius.circular(999.r),
                            border: Border.all(color: const Color(0xFFD8E2EE)),
                          ),
                          alignment: Alignment.center,
                          child: TextField(
                            focusNode: focusNode,
                            onChanged: onTextInputChanged,
                            style: TextStyle(fontSize: 14.sp),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              hintText: 'Search emojis',
                              hintStyle: TextStyle(
                                fontSize: 13.sp,
                                color: Colors.black45,
                              ),
                              isDense: true,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: EdgeInsets.fromLTRB(6.w, 4.h, 6.w, 6.h),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      childAspectRatio: 1,
                    ),
                    itemCount: results.length,
                    itemBuilder: (context, index) {
                      return buildEmoji(
                        results[index],
                        emojiSize,
                        emojiBoxSize,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class AudioMessagePlayer extends StatefulWidget {
  const AudioMessagePlayer({super.key, required this.filePath});

  final String filePath;

  @override
  State<AudioMessagePlayer> createState() => _AudioMessagePlayerState();
}

class _AudioMessagePlayerState extends State<AudioMessagePlayer> {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerState>? _stateSub;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _isPlaying = false;
  double _speed = 1.0;

  @override
  void initState() {
    super.initState();
    _durationSub = _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _positionSub = _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _isPlaying = s == PlayerState.playing);
    });
  }

  @override
  void dispose() {
    _durationSub?.cancel();
    _positionSub?.cancel();
    _stateSub?.cancel();
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_isPlaying) {
      await _player.pause();
      return;
    }
    if (_position >= _duration && _duration > Duration.zero) {
      await _player.seek(Duration.zero);
    }
    await _player.setPlaybackRate(_speed);
    await _player.play(DeviceFileSource(widget.filePath));
  }

  Future<void> _setSpeed(double s) async {
    _speed = s;
    setState(() {});
    await _player.setPlaybackRate(s);
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = max(1, _duration.inMilliseconds);
    final posMs = _position.inMilliseconds.clamp(0, totalMs);
    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: _toggle,
                icon: Icon(
                  _isPlaying ? Icons.pause_circle : Icons.play_circle_fill,
                ),
              ),
              Expanded(
                child: Slider(
                  value: posMs.toDouble(),
                  max: totalMs.toDouble(),
                  min: 0,
                  onChanged: (v) async {
                    final target = Duration(milliseconds: v.toInt());
                    setState(() => _position = target);
                    await _player.seek(target);
                  },
                ),
              ),
            ],
          ),
          Row(
            children: [
              Text(
                '${_fmt(_position)} / ${_fmt(_duration)}',
                style: const TextStyle(fontSize: 11),
              ),
              const Spacer(),
              PopupMenuButton<double>(
                tooltip: 'Speed',
                onSelected: _setSpeed,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 0.75, child: Text('0.75x')),
                  PopupMenuItem(value: 1.0, child: Text('1.0x')),
                  PopupMenuItem(value: 1.25, child: Text('1.25x')),
                  PopupMenuItem(value: 1.5, child: Text('1.5x')),
                  PopupMenuItem(value: 2.0, child: Text('2.0x')),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black12,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_speed}x',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fmt(Duration d) {
    final mm = d.inMinutes.toString().padLeft(2, '0');
    final ss = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }
}

class FullImageView extends StatelessWidget {
  const FullImageView({super.key, required this.path, required this.title});

  final String path;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      backgroundColor: Colors.black,
      body: Center(
        child: InteractiveViewer(
          minScale: 0.8,
          maxScale: 4,
          child: Image.file(File(path), fit: BoxFit.contain),
        ),
      ),
    );
  }
}

class FullVideoView extends StatefulWidget {
  const FullVideoView({super.key, required this.path, required this.title});

  final String path;
  final String title;

  @override
  State<FullVideoView> createState() => _FullVideoViewState();
}

class _FullVideoViewState extends State<FullVideoView> {
  late final VideoPlayerController _controller;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.path))
      ..initialize().then((_) {
        if (mounted) setState(() {});
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: Colors.black,
      body: Center(
        child: !_controller.value.isInitialized
            ? const CircularProgressIndicator()
            : AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          setState(() {
            if (_controller.value.isPlaying) {
              _controller.pause();
            } else {
              _controller.play();
            }
          });
        },
        child: Icon(
          _controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
        ),
      ),
    );
  }
}

class AndroidBackgroundService {
  static const _channel = MethodChannel('offline_chat/background_service');

  Future<void> start({required String displayName}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('startService', {'displayName': displayName});
    } catch (_) {}
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopService');
    } catch (_) {}
  }

  Future<bool> isRunning() async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isServiceRunning');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }
}

class AndroidWidgetBridge {
  static const _channel = MethodChannel('offline_chat/widget');

  Future<void> refreshWidget() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('refreshWidget');
    } catch (_) {}
  }

  Future<String?> consumePendingWidgetPing() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('consumePendingWidgetPing');
    } catch (_) {
      return null;
    }
  }
}

class AppState extends ChangeNotifier {
  AppState({required this.db, required this.notifications});

  final LocalDb db;
  final NotificationService notifications;

  static const _serviceId = 'com.example.chatxo.nearbychat';
  static const _strategy = Strategy.P2P_CLUSTER;
  static const _maxImageBytes = 2 * 1024 * 1024;
  static const _maxVideoBytes = 8 * 1024 * 1024;
  static const _maxAudioBytes = 3 * 1024 * 1024;
  static const _maxFileBytes = 50 * 1024 * 1024;

  final Nearby _nearby = Nearby();
  final AndroidBackgroundService _backgroundService =
      AndroidBackgroundService();
  final AndroidWidgetBridge _widgetBridge = AndroidWidgetBridge();
  final _uuid = const Uuid();

  String myPeerId = '';
  String displayName = 'User';
  bool readReceiptsEnabled = true;
  bool isDiscoverable = false;
  bool discoveryBusy = false;
  String discoveryStatusMessage = 'Discovery is off.';

  final List<DiscoveredPeer> nearbyPeers = [];
  final Map<String, PeerConnection> peerById = {};
  final Map<String, String> endpointToPeer = {};
  final List<IncomingInvite> pendingInvites = [];

  final List<ChatSummary> chats = [];
  final List<ChatMessage> _messages = [];
  final List<OutgoingQueueItem> _outgoingQueue = [];
  final Map<String, TransferProgress> _transferProgressByMessageId = {};
  final Map<int, OutgoingTransferContext> _outgoingTransfers = {};
  final Map<int, PendingIncomingFile> _incomingFileByPayloadId = {};
  final Map<int, Map<String, dynamic>> _incomingFileMetaByPayloadId = {};
  final Set<String> _autoConnectingEndpoints = {};

  Future<void> init() async {
    myPeerId = await db.getOrCreateSetting('my_peer_id', _uuid.v4());
    displayName = await db.getOrCreateSetting(
      'display_name',
      'User-${myPeerId.substring(0, 5)}',
    );
    readReceiptsEnabled =
        (await db.getOrCreateSetting('read_receipts_enabled', '1')) == '1';
    await _ensurePermissions();
    await _loadFromDb();
    final shouldResumeDiscovery =
        (await db.getOrCreateSetting('discoverable_enabled', '0')) == '1';
    if (shouldResumeDiscovery) {
      await toggleDiscovery(true);
    } else if (Platform.isAndroid && await _backgroundService.isRunning()) {
      await _backgroundService.stop();
    }
    await _maybeHandleWidgetPing();
  }

  Future<void> _maybeHandleWidgetPing() async {
    final chatId = await _widgetBridge.consumePendingWidgetPing();
    if (chatId == null || chatId.isEmpty) return;
    final chat = chatById(chatId);
    if (chat == null) return;
    await sendPing(chatId);
    discoveryStatusMessage = 'Ping sent to ${chat.title} from home widget.';
    notifyListeners();
  }

  Future<void> setWidgetPingTarget(ChatSummary chat) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('widget_ping_chat_id', chat.id);
    await prefs.setString('widget_ping_chat_title', chat.title);
    await _widgetBridge.refreshWidget();
  }

  Future<void> _ensurePermissions() async {
    await [
      Permission.location,
      Permission.nearbyWifiDevices,
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.bluetoothAdvertise,
      Permission.notification,
      Permission.microphone,
      Permission.camera,
      Permission.photos,
    ].request();
  }

  Future<bool> _ensureNearbyReady() async {
    await _ensurePermissions();
    final denied = <String>[];
    if (!await Permission.location.isGranted) denied.add('Location permission');
    if (Platform.isAndroid && !await Permission.nearbyWifiDevices.isGranted) {
      denied.add('Nearby Wi-Fi permission');
    }
    if (!await Permission.bluetoothScan.isGranted)
      denied.add('Bluetooth scan permission');
    if (!await Permission.bluetoothConnect.isGranted)
      denied.add('Bluetooth connect permission');
    if (!await Permission.bluetoothAdvertise.isGranted)
      denied.add('Bluetooth advertise permission');

    if (denied.isNotEmpty) {
      discoveryStatusMessage = 'Grant permissions: ${denied.join(', ')}';
      notifyListeners();
      return false;
    }

    final locationService = await Permission.locationWhenInUse.serviceStatus;
    if (locationService != ServiceStatus.enabled) {
      discoveryStatusMessage = 'Turn on Location services.';
      notifyListeners();
      return false;
    }
    return true;
  }

  Future<void> updateDisplayName(String name) async {
    if (name.isEmpty) return;
    displayName = name;
    await db.setSetting('display_name', name);
    notifyListeners();
    if (isDiscoverable) {
      await toggleDiscovery(false);
      await toggleDiscovery(true);
    }
  }

  Future<void> setReadReceiptsEnabled(bool enabled) async {
    readReceiptsEnabled = enabled;
    await db.setSetting('read_receipts_enabled', enabled ? '1' : '0');
    notifyListeners();
  }

  List<PeerConnection> get connectedPeers =>
      peerById.values.where((e) => e.connected).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  bool isPeerConnected(DiscoveredPeer peer) {
    final byEndpoint = peerById.values.any(
      (p) => p.connected && p.endpointId == peer.endpointId,
    );
    if (byEndpoint) return true;
    final mappedPeerId = endpointToPeer[peer.endpointId];
    if (mappedPeerId == null) return false;
    return peerById[mappedPeerId]?.connected ?? false;
  }

  ChatSummary? chatById(String chatId) {
    for (final c in chats) {
      if (c.id == chatId) return c;
    }
    return null;
  }

  bool isChatConnected(String chatId) {
    final chat = chatById(chatId);
    if (chat == null) return false;
    return _chatEndpoints(chat).isNotEmpty;
  }

  String chatConnectionLabel(String chatId) {
    final chat = chatById(chatId);
    if (chat == null) return 'Not connected';
    final connectedCount = chat.memberPeerIds
        .where((id) => id != myPeerId)
        .map((id) => peerById[id])
        .whereType<PeerConnection>()
        .where((p) => p.connected)
        .length;
    final totalOthers = max(0, chat.memberPeerIds.length - 1);
    if (chat.isGroup) {
      return connectedCount > 0
          ? '$connectedCount/$totalOthers connected'
          : 'Not connected';
    }
    return connectedCount > 0 ? 'Connected' : 'Not connected';
  }

  List<ChatMessage> messagesForChat(String chatId) {
    final list = _messages.where((m) => m.chatId == chatId).toList();
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  ChatMessage? messageById(String id) {
    for (final m in _messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  TransferProgress? transferProgressForMessage(String messageId) =>
      _transferProgressByMessageId[messageId];

  bool isQueuedMessage(String messageId) => _outgoingQueue.any((e) {
    try {
      final p = jsonDecode(e.payloadJson) as Map<String, dynamic>;
      return p['messageId'] == messageId;
    } catch (_) {
      return false;
    }
  });

  Future<void> toggleDiscovery(bool enable) async {
    if (enable == isDiscoverable) return;
    discoveryBusy = true;
    notifyListeners();
    if (!enable) {
      await _nearby.stopAdvertising();
      await _nearby.stopDiscovery();
      await db.setSetting('discoverable_enabled', '0');
      await _backgroundService.stop();
      isDiscoverable = false;
      discoveryBusy = false;
      discoveryStatusMessage = 'Discovery stopped.';
      nearbyPeers.clear();
      notifyListeners();
      return;
    }

    if (!await _ensureNearbyReady()) {
      discoveryBusy = false;
      isDiscoverable = false;
      notifyListeners();
      return;
    }

    try {
      await db.setSetting('discoverable_enabled', '1');
      await _backgroundService.start(displayName: displayName);
      final advertisingStarted = await _nearby.startAdvertising(
        '$displayName|$myPeerId',
        _strategy,
        serviceId: _serviceId,
        onConnectionInitiated: _onConnectionInitiated,
        onConnectionResult: _onConnectionResult,
        onDisconnected: _onDisconnected,
      );

      final discoveryStarted = await _nearby.startDiscovery(
        '$displayName|$myPeerId',
        _strategy,
        serviceId: _serviceId,
        onEndpointFound: (id, name, serviceId) {
          if (id.isEmpty) return;
          final parts = name.split('|');
          final parsedName = parts.isNotEmpty ? parts.first : name;
          final parsedPeerId = parts.length > 1 ? parts[1] : id;
          if (parsedPeerId == myPeerId) return;
          nearbyPeers.removeWhere((e) => e.endpointId == id);
          nearbyPeers.add(
            DiscoveredPeer(
              endpointId: id,
              name: parsedName,
              serviceId: serviceId,
            ),
          );
          discoveryStatusMessage =
              'Found ${nearbyPeers.length} nearby device(s).';
          unawaited(
            _attemptAutoConnect(
              DiscoveredPeer(
                endpointId: id,
                name: parsedName,
                serviceId: serviceId,
              ),
            ),
          );
          notifyListeners();
        },
        onEndpointLost: (id) {
          _autoConnectingEndpoints.remove(id);
          nearbyPeers.removeWhere((e) => e.endpointId == id);
          notifyListeners();
        },
      );

      isDiscoverable = advertisingStarted && discoveryStarted;
      discoveryStatusMessage = isDiscoverable
          ? 'Discovery active. Devices can find you now.'
          : 'Failed to start discovery. Check permissions and toggle again.';
      if (!isDiscoverable) {
        await _nearby.stopAdvertising();
        await _nearby.stopDiscovery();
        await db.setSetting('discoverable_enabled', '0');
      }
    } on PlatformException catch (e) {
      isDiscoverable = false;
      await db.setSetting('discoverable_enabled', '0');
      discoveryStatusMessage = _friendlyDiscoveryError(e);
    } catch (e) {
      isDiscoverable = false;
      await db.setSetting('discoverable_enabled', '0');
      discoveryStatusMessage =
          'Discovery could not start. Toggle Nearby again.';
    }
    discoveryBusy = false;
    notifyListeners();
  }

  String _friendlyDiscoveryError(PlatformException e) {
    final raw = '${e.code} ${e.message ?? ''}'.toLowerCase();
    if (raw.contains('permission') || raw.contains('missing permission')) {
      return 'Nearby permissions missing. Allow Bluetooth, Nearby devices, Location, and NFC.';
    }
    if (raw.contains('location')) {
      return 'Location must be enabled for nearby discovery.';
    }
    if (raw.contains('bluetooth')) {
      return 'Bluetooth is off. Turn it on and retry.';
    }
    if (raw.contains('already advertising') ||
        raw.contains('already discovering')) {
      return 'Nearby is already running. Use Refresh if device list is stale.';
    }
    return 'Nearby could not start on this device right now. Retry after enabling Bluetooth + Location.';
  }

  Future<void> refreshDiscovery() async {
    if (discoveryBusy) return;
    if (isDiscoverable) {
      await toggleDiscovery(false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    await toggleDiscovery(true);
  }

  Future<void> connectToPeer(
    DiscoveredPeer peer, {
    required String introMessage,
    String? introPhotoPath,
  }) async {
    final requested = await _nearby.requestConnection(
      '$displayName|$myPeerId',
      peer.endpointId,
      onConnectionInitiated: _onConnectionInitiated,
      onConnectionResult: _onConnectionResult,
      onDisconnected: _onDisconnected,
    );
    if (!requested) {
      discoveryStatusMessage =
          'Connection request failed. Try rescan and reconnect.';
      notifyListeners();
      return;
    }

    final pending = PendingOutgoingIntro(
      endpointId: peer.endpointId,
      introMessage: introMessage,
      introPhotoPath: introPhotoPath,
    );
    _pendingOutgoingIntros[peer.endpointId] = pending;
  }

  final Map<String, PendingOutgoingIntro> _pendingOutgoingIntros = {};

  Future<void> _attemptAutoConnect(DiscoveredPeer peer) async {
    if (!isDiscoverable) return;
    if (_autoConnectingEndpoints.contains(peer.endpointId)) return;
    if (isPeerConnected(peer)) return;
    final knownPeerId = endpointToPeer[peer.endpointId];
    if (knownPeerId != null && (peerById[knownPeerId]?.connected ?? false)) {
      return;
    }
    _autoConnectingEndpoints.add(peer.endpointId);
    final requested = await _nearby.requestConnection(
      '$displayName|$myPeerId',
      peer.endpointId,
      onConnectionInitiated: _onConnectionInitiated,
      onConnectionResult: _onConnectionResult,
      onDisconnected: _onDisconnected,
    );
    if (!requested) {
      _autoConnectingEndpoints.remove(peer.endpointId);
    }
  }

  void _onConnectionInitiated(String endpointId, ConnectionInfo info) async {
    final nameParts = info.endpointName.split('|');
    final peerName = nameParts.first;
    final peerId = nameParts.length > 1 ? nameParts[1] : endpointId;

    endpointToPeer[endpointId] = peerId;
    peerById[peerId] = PeerConnection(
      peerId: peerId,
      endpointId: endpointId,
      name: peerName,
      connected: false,
      lastSeen: DateTime.now(),
    );

    await _nearby.acceptConnection(
      endpointId,
      onPayLoadRecieved: (id, payload) => _handlePayload(id, payload),
      onPayloadTransferUpdate: (id, update) =>
          _onPayloadTransferUpdate(id, update),
    );

    notifyListeners();
  }

  void _onConnectionResult(String endpointId, Status status) async {
    _autoConnectingEndpoints.remove(endpointId);
    if (status != Status.CONNECTED) {
      discoveryStatusMessage = 'Connection failed with status: ${status.name}';
      notifyListeners();
      return;
    }
    discoveryStatusMessage = 'Connected.';
    final peerId = endpointToPeer[endpointId] ?? endpointId;
    final existing = peerById[peerId];
    if (existing != null) {
      peerById[peerId] = existing.copyWith(
        connected: true,
        endpointId: endpointId,
        lastSeen: DateTime.now(),
      );
    }

    final intro = _pendingOutgoingIntros.remove(endpointId);
    if (intro != null) {
      await _sendPacket(endpointId, {
        'type': 'connection_request',
        'fromPeerId': myPeerId,
        'fromName': displayName,
        'message': intro.introMessage,
        'replyTo': null,
        if (intro.introPhotoPath != null)
          'photo': await _encodeAttachment(
            intro.introPhotoPath!,
            maxBytes: _maxImageBytes,
            mediaType: ChatMediaType.image,
          ),
      });
    } else {
      final localChat = await _ensureDirectChat(
        _directChatId(peerId),
        peerId,
        existing?.name ?? 'Peer',
      );
      await _sendPacket(endpointId, {
        'type': 'auto_connect',
        'chatId': localChat.id,
        'fromPeerId': myPeerId,
        'fromName': displayName,
      });
    }

    await db.upsertPeer(peerById[peerId]!);
    await _flushQueuedMessages();
    notifyListeners();
  }

  void _onDisconnected(String endpointId) async {
    _autoConnectingEndpoints.remove(endpointId);
    final peerId = endpointToPeer[endpointId] ?? endpointId;
    final existing = peerById[peerId];
    if (existing != null) {
      peerById[peerId] = existing.copyWith(
        connected: false,
        lastSeen: DateTime.now(),
      );
      await db.upsertPeer(peerById[peerId]!);
    }
    notifyListeners();
  }

  Future<void> _sendPacket(String endpointId, Map<String, dynamic> data) async {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(data)));
    await _nearby.sendBytesPayload(endpointId, bytes);
  }

  Future<bool> _safeSendPacket(
    String endpointId,
    Map<String, dynamic> data,
  ) async {
    try {
      await _sendPacket(endpointId, data);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> _encodeAttachment(
    String path, {
    required int maxBytes,
    required ChatMediaType mediaType,
  }) async {
    final file = File(path);
    final bytes = await file.readAsBytes();
    if (bytes.length > maxBytes) {
      throw Exception('Attachment too large (${bytes.length} bytes).');
    }
    return {
      'name': p.basename(path),
      'ext': p.extension(path),
      'type': mediaType.name,
      'data': base64Encode(bytes),
    };
  }

  Future<void> _handlePayload(String endpointId, Payload payload) async {
    if (payload.type == PayloadType.FILE) {
      final filePath = await _resolveIncomingFilePath(payload);
      if (filePath != null) {
        _incomingFileByPayloadId[payload.id] = PendingIncomingFile(
          endpointId: endpointId,
          payloadId: payload.id,
          filePath: filePath,
        );
        await _tryFinalizeIncomingFile(payload.id);
      }
      return;
    }
    if (payload.type != PayloadType.BYTES) return;
    final raw = payload.bytes;
    if (raw == null) return;
    Map<String, dynamic> packet;
    try {
      packet = jsonDecode(utf8.decode(raw));
    } catch (_) {
      return;
    }

    final type = packet['type'];
    if (type == 'hello') {
      return;
    }

    if (type == 'auto_connect') {
      final peerId = packet['fromPeerId'] as String;
      final fromName = packet['fromName'] as String? ?? 'Peer';
      final chatId = packet['chatId'] as String? ?? _directChatId(peerId);
      await _ensureDirectChat(chatId, peerId, fromName);
      notifyListeners();
      return;
    }

    if (type == 'connection_request') {
      final fromPeerId = packet['fromPeerId'] as String;
      final fromName = packet['fromName'] as String? ?? 'Unknown';
      final message = packet['message'] as String? ?? '';
      endpointToPeer[endpointId] = fromPeerId;
      peerById[fromPeerId] = PeerConnection(
        peerId: fromPeerId,
        endpointId: endpointId,
        name: fromName,
        connected: true,
        lastSeen: DateTime.now(),
      );
      await db.upsertPeer(peerById[fromPeerId]!);

      String? introPhotoPath;
      if (packet['photo'] != null) {
        introPhotoPath = await _saveIncomingAttachment(
          packet['photo'] as Map<String, dynamic>,
        );
      }

      pendingInvites.removeWhere((i) => i.fromPeerId == fromPeerId);
      pendingInvites.add(
        IncomingInvite(
          endpointId: endpointId,
          fromPeerId: fromPeerId,
          fromName: fromName,
          message: message,
          photoPath: introPhotoPath,
        ),
      );
      await notifications.showConnectionRequestAlert(
        sender: fromName,
        message: message,
      );
      notifyListeners();
      return;
    }

    if (type == 'connection_accept') {
      final chat = await _ensureDirectChat(
        packet['chatId'] as String,
        packet['fromPeerId'] as String,
        packet['fromName'] as String,
      );
      await _sendPacket(endpointId, {'type': 'chat_sync', 'chatId': chat.id});
      notifyListeners();
      return;
    }

    if (type == 'connection_reject') {
      await _nearby.disconnectFromEndpoint(endpointId);
      return;
    }

    if (type == 'group_update') {
      await _upsertGroupFromPacket(packet);
      notifyListeners();
      return;
    }

    if (type == 'disconnect_chat') {
      final chatId = packet['chatId'] as String;
      await disconnectChat(chatId, sendPacket: false);
      return;
    }

    if (type == 'chat_message') {
      final message = await _messageFromPacket(packet);
      await _insertMessage(message, notifyIncoming: true);
      return;
    }

    if (type == 'message_read') {
      final messageId = packet['messageId'] as String?;
      if (messageId == null) return;
      final readAtRaw = packet['readAt'] as String?;
      final readAt = readAtRaw == null
          ? DateTime.now()
          : DateTime.parse(readAtRaw);
      await _markMessageRead(messageId, readAt);
      return;
    }

    if (type == 'ping') {
      final chatId = packet['chatId'] as String;
      final fromName = packet['fromName'] as String? ?? 'Someone';
      final msg = ChatMessage(
        id: _uuid.v4(),
        chatId: chatId,
        senderPeerId: packet['fromPeerId'] as String? ?? 'unknown',
        senderName: fromName,
        type: ChatMessageType.text,
        content: '🔔 Ping from $fromName',
        createdAt: DateTime.now(),
      );
      await _insertMessage(msg, notifyIncoming: false);
      await notifications.showPingAlert(chatId: chatId, sender: fromName);
      return;
    }

    if (type == 'file_meta') {
      final payloadId = packet['payloadId'] as int;
      _incomingFileMetaByPayloadId[payloadId] = packet;
      await _tryFinalizeIncomingFile(payloadId);
      return;
    }
  }

  Future<String?> _resolveIncomingFilePath(Payload payload) async {
    if (payload.uri != null) {
      final dir = await getTemporaryDirectory();
      final dest = p.join(
        dir.path,
        'incoming_${payload.id}_${DateTime.now().millisecondsSinceEpoch}',
      );
      final ok = await _nearby.copyFileAndDeleteOriginal(payload.uri!, dest);
      if (ok) return dest;
    }
    return null;
  }

  Future<void> _onPayloadTransferUpdate(
    String endpointId,
    PayloadTransferUpdate update,
  ) async {
    final out = _outgoingTransfers[update.id];
    if (out != null) {
      _transferProgressByMessageId[out.messageId] = TransferProgress(
        sentBytes: update.bytesTransferred,
        totalBytes: update.totalBytes <= 0 ? out.totalBytes : update.totalBytes,
        done: update.status == PayloadStatus.SUCCESS,
        failed: update.status == PayloadStatus.FAILURE,
      );
      if (update.status == PayloadStatus.SUCCESS ||
          update.status == PayloadStatus.FAILURE) {
        _outgoingTransfers.remove(update.id);
      }
      notifyListeners();
    }

    if (update.status == PayloadStatus.SUCCESS) {
      await _tryFinalizeIncomingFile(update.id);
    }
  }

  Future<void> _tryFinalizeIncomingFile(int payloadId) async {
    final file = _incomingFileByPayloadId[payloadId];
    final meta = _incomingFileMetaByPayloadId[payloadId];
    if (file == null || meta == null) return;

    final message = ChatMessage(
      id: meta['id'] as String,
      chatId: meta['chatId'] as String,
      senderPeerId: meta['senderPeerId'] as String,
      senderName: meta['senderName'] as String? ?? 'Peer',
      type: ChatMessageType.values.firstWhere(
        (e) => e.name == (meta['messageType'] as String),
        orElse: () => ChatMessageType.file,
      ),
      content: meta['content'] as String?,
      replyToId: meta['replyToId'] as String?,
      localPath: await _copyToStorage(file.filePath),
      fileName: meta['fileName'] as String?,
      createdAt: DateTime.parse(meta['createdAt'] as String),
    );
    await _insertMessage(message, notifyIncoming: true);
    _incomingFileByPayloadId.remove(payloadId);
    _incomingFileMetaByPayloadId.remove(payloadId);
  }

  Future<void> acceptInvite(IncomingInvite invite) async {
    final chatId = _directChatId(invite.fromPeerId);
    final chat = await _ensureDirectChat(
      chatId,
      invite.fromPeerId,
      invite.fromName,
    );
    await _sendPacket(invite.endpointId, {
      'type': 'connection_accept',
      'chatId': chat.id,
      'fromPeerId': myPeerId,
      'fromName': displayName,
    });

    if (invite.photoPath != null) {
      await sendMediaMessage(
        chat.id,
        filePath: invite.photoPath!,
        mediaType: ChatMediaType.image,
        systemSenderName: invite.fromName,
      );
    }

    pendingInvites.removeWhere((i) => i.fromPeerId == invite.fromPeerId);
    notifyListeners();
  }

  Future<void> rejectInvite(IncomingInvite invite) async {
    await _sendPacket(invite.endpointId, {'type': 'connection_reject'});
    await _nearby.disconnectFromEndpoint(invite.endpointId);
    pendingInvites.removeWhere((i) => i.fromPeerId == invite.fromPeerId);
    notifyListeners();
  }

  Future<void> createGroupChat({
    required String title,
    required Set<String> memberPeerIds,
  }) async {
    final ids = [myPeerId, ...memberPeerIds]..sort();
    final chatId = 'group_${ids.join('_')}';
    final chat = ChatSummary(
      id: chatId,
      title: title,
      isGroup: true,
      memberPeerIds: ids,
      lastMessagePreview: 'Group created',
      updatedAt: DateTime.now(),
    );
    await db.upsertChat(chat);
    _replaceChat(chat);

    for (final peerId in memberPeerIds) {
      final peer = peerById[peerId];
      if (peer == null || !peer.connected || peer.endpointId == null) continue;
      final ok = await _safeSendPacket(peer.endpointId!, {
        'type': 'group_update',
        'chatId': chat.id,
        'title': title,
        'members': ids,
      });
      if (!ok) {
        peerById[peerId] = peer.copyWith(
          connected: false,
          lastSeen: DateTime.now(),
        );
        await db.upsertPeer(peerById[peerId]!);
      }
    }
    notifyListeners();
  }

  Future<ChatSummary?> createWalkieChannel({
    required String title,
    required Set<String> memberPeerIds,
  }) async {
    if (memberPeerIds.isEmpty) return null;
    if (memberPeerIds.length == 1) {
      final peerId = memberPeerIds.first;
      final peer = peerById[peerId];
      if (peer == null) return null;
      return _ensureDirectChat(_directChatId(peerId), peerId, peer.name);
    }
    await createGroupChat(title: 'WT • $title', memberPeerIds: memberPeerIds);
    final ids = [myPeerId, ...memberPeerIds]..sort();
    final chatId = 'group_${ids.join('_')}';
    return chatById(chatId);
  }

  Future<void> sendTextMessage(
    String chatId,
    String text, {
    String? replyToId,
  }) async {
    final chat = chatById(chatId);
    if (chat == null) return;
    final message = ChatMessage(
      id: _uuid.v4(),
      chatId: chatId,
      senderPeerId: myPeerId,
      senderName: displayName,
      type: ChatMessageType.text,
      content: text,
      createdAt: DateTime.now(),
      replyToId: replyToId,
    );
    await _insertMessage(message);
    final queuePayload = {
      'kind': 'text',
      'chatId': chat.id,
      'messageId': message.id,
      'packet': {
        'type': 'chat_message',
        'id': message.id,
        'chatId': chat.id,
        'senderPeerId': myPeerId,
        'senderName': displayName,
        'messageType': message.type.name,
        'content': message.content,
        'replyToId': message.replyToId,
        'createdAt': message.createdAt.toIso8601String(),
      },
    };
    await _enqueueOutgoing(chat.id, queuePayload);
    await _flushQueuedMessages(chat.id);
  }

  Future<void> sendPing(String chatId) async {
    final chat = chatById(chatId);
    if (chat == null) return;
    final pingMsg = ChatMessage(
      id: _uuid.v4(),
      chatId: chatId,
      senderPeerId: myPeerId,
      senderName: displayName,
      type: ChatMessageType.text,
      content: '🔔 You pinged ${chat.isGroup ? 'the group' : chat.title}',
      createdAt: DateTime.now(),
    );
    await _insertMessage(pingMsg, notifyIncoming: false);
    for (final endpointId in _chatEndpoints(chat)) {
      await _sendPacket(endpointId, {
        'type': 'ping',
        'chatId': chat.id,
        'fromPeerId': myPeerId,
        'fromName': displayName,
        'sentAt': DateTime.now().toIso8601String(),
      });
    }
  }

  Future<void> sendMediaMessage(
    String chatId, {
    required String filePath,
    required ChatMediaType mediaType,
    String? replyToId,
    String? systemSenderName,
  }) async {
    final chat = chatById(chatId);
    if (chat == null) return;

    final limit = switch (mediaType) {
      ChatMediaType.image => _maxImageBytes,
      ChatMediaType.video => _maxVideoBytes,
      ChatMediaType.audio => _maxAudioBytes,
      ChatMediaType.file => _maxFileBytes,
    };

    final storedPath = await _copyToStorage(filePath);
    final bytes = await File(storedPath).length();
    if (bytes > limit) {
      throw Exception('Attachment too large ($bytes bytes).');
    }
    final message = ChatMessage(
      id: _uuid.v4(),
      chatId: chatId,
      senderPeerId: systemSenderName == null ? myPeerId : 'system',
      senderName: systemSenderName ?? displayName,
      type: _toMessageType(mediaType),
      content: mediaType == ChatMediaType.audio ? 'Voice message' : null,
      localPath: storedPath,
      fileName: p.basename(storedPath),
      createdAt: DateTime.now(),
      replyToId: replyToId,
    );

    await _insertMessage(message);

    if (systemSenderName == null) {
      await _enqueueOutgoing(chat.id, {
        'kind': 'media',
        'chatId': chat.id,
        'messageId': message.id,
        'filePath': storedPath,
        'fileName': message.fileName,
        'messageType': message.type.name,
        'content': message.content,
        'replyToId': replyToId,
        'createdAt': message.createdAt.toIso8601String(),
      });
      await _flushQueuedMessages(chat.id);
    }
  }

  Future<void> disconnectChat(String chatId, {bool sendPacket = true}) async {
    final chat = chatById(chatId);
    if (chat == null || chat.isGroup) return;

    for (final peerId in chat.memberPeerIds.where((e) => e != myPeerId)) {
      final peer = peerById[peerId];
      if (peer?.endpointId == null) continue;
      if (sendPacket) {
        await _sendPacket(peer!.endpointId!, {
          'type': 'disconnect_chat',
          'chatId': chatId,
        });
      }
      await _nearby.disconnectFromEndpoint(peer!.endpointId!);
    }

    final idx = chats.indexWhere((c) => c.id == chatId);
    if (idx >= 0) {
      chats[idx] = chats[idx].copyWith(
        lastMessagePreview: 'Disconnected',
        updatedAt: DateTime.now(),
      );
      await db.upsertChat(chats[idx]);
    }
    notifyListeners();
  }

  Future<void> _enqueueOutgoing(
    String chatId,
    Map<String, dynamic> payload,
  ) async {
    final item = OutgoingQueueItem(
      id: _uuid.v4(),
      chatId: chatId,
      payloadJson: jsonEncode(payload),
      createdAt: DateTime.now(),
    );
    _outgoingQueue.add(item);
    await db.insertOutgoingQueue(item);
  }

  Future<void> _flushQueuedMessages([String? onlyChatId]) async {
    final list = _outgoingQueue.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final item in list) {
      if (onlyChatId != null && item.chatId != onlyChatId) continue;
      final chat = chatById(item.chatId);
      if (chat == null) continue;
      final endpoints = _chatEndpoints(chat);
      if (endpoints.isEmpty) continue;
      Map<String, dynamic> p;
      try {
        p = jsonDecode(item.payloadJson) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      final kind = p['kind'] as String?;
      try {
        if (kind == 'text') {
          final packet = (p['packet'] as Map).cast<String, dynamic>();
          for (final endpointId in endpoints) {
            await _sendPacket(endpointId, packet);
          }
        } else if (kind == 'media') {
          final filePath = p['filePath'] as String;
          final messageId = p['messageId'] as String;
          final typeName = p['messageType'] as String;
          final type = ChatMessageType.values.firstWhere(
            (e) => e.name == typeName,
            orElse: () => ChatMessageType.file,
          );
          final total = await File(filePath).length();
          _transferProgressByMessageId[messageId] = TransferProgress(
            sentBytes: 0,
            totalBytes: total,
            done: false,
            failed: false,
          );
          notifyListeners();
          for (final endpointId in endpoints) {
            final payloadId = await _nearby.sendFilePayload(
              endpointId,
              filePath,
            );
            _outgoingTransfers[payloadId] = OutgoingTransferContext(
              messageId: messageId,
              endpointId: endpointId,
              totalBytes: total,
            );
            await _sendPacket(endpointId, {
              'type': 'file_meta',
              'payloadId': payloadId,
              'id': messageId,
              'chatId': p['chatId'],
              'senderPeerId': myPeerId,
              'senderName': displayName,
              'messageType': type.name,
              'content': p['content'],
              'replyToId': p['replyToId'],
              'createdAt': p['createdAt'],
              'fileName': p['fileName'],
            });
          }
        }
        _outgoingQueue.removeWhere((e) => e.id == item.id);
        await db.deleteOutgoingQueue(item.id);
      } catch (_) {
        // keep queued for next reconnect
      }
    }
  }

  Future<String?> saveAttachment(ChatMessage message) async {
    if (message.localPath == null) return null;
    final src = File(message.localPath!);
    if (!await src.exists()) return null;
    final dir = await getApplicationDocumentsDirectory();
    final savedDir = Directory(p.join(dir.path, 'saved'));
    if (!await savedDir.exists()) {
      await savedDir.create(recursive: true);
    }
    final out = File(
      p.join(
        savedDir.path,
        '${DateTime.now().millisecondsSinceEpoch}_${message.fileName ?? p.basename(src.path)}',
      ),
    );
    await src.copy(out.path);
    return out.path;
  }

  Future<void> clearChat(String chatId, {bool olderThan24Hours = false}) async {
    if (olderThan24Hours) {
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      await db.clearChatMessagesOlderThan(chatId, cutoff);
      _messages.removeWhere(
        (m) => m.chatId == chatId && m.createdAt.isBefore(cutoff),
      );
    } else {
      final files = _messages
          .where((m) => m.chatId == chatId && m.localPath != null)
          .map((e) => e.localPath!)
          .toList();
      for (final fp in files) {
        final f = File(fp);
        if (await f.exists()) {
          await f.delete();
        }
      }
      await db.clearChatMessages(chatId);
      _messages.removeWhere((m) => m.chatId == chatId);
    }
    final chat = chatById(chatId);
    if (chat != null) {
      final updated = chat.copyWith(
        lastMessagePreview: 'No messages',
        updatedAt: DateTime.now(),
      );
      _replaceChat(updated);
      await db.upsertChat(updated);
    }
    notifyListeners();
  }

  List<String> _chatEndpoints(ChatSummary chat) {
    return chat.memberPeerIds
        .where((id) => id != myPeerId)
        .map((id) => peerById[id])
        .whereType<PeerConnection>()
        .where((p) => p.connected && p.endpointId != null)
        .map((p) => p.endpointId!)
        .toList();
  }

  Future<ChatSummary> _ensureDirectChat(
    String chatId,
    String peerId,
    String peerName,
  ) async {
    final existing = chatById(chatId);
    if (existing != null) return existing;
    final chat = ChatSummary(
      id: chatId,
      title: peerName,
      isGroup: false,
      memberPeerIds: [myPeerId, peerId],
      lastMessagePreview: 'Connected',
      updatedAt: DateTime.now(),
    );
    await db.upsertChat(chat);
    _replaceChat(chat);
    return chat;
  }

  Future<void> _upsertGroupFromPacket(Map<String, dynamic> packet) async {
    final members = (packet['members'] as List<dynamic>)
        .cast<String>()
        .toList();
    final chat = ChatSummary(
      id: packet['chatId'] as String,
      title: packet['title'] as String,
      isGroup: true,
      memberPeerIds: members,
      lastMessagePreview: 'Group active',
      updatedAt: DateTime.now(),
    );
    await db.upsertChat(chat);
    _replaceChat(chat);
  }

  Future<ChatMessage> _messageFromPacket(Map<String, dynamic> packet) async {
    String? localPath;
    String? fileName;
    final attachment = packet['attachment'] as Map<String, dynamic>?;
    final type = ChatMessageType.values.firstWhere(
      (e) => e.name == (packet['messageType'] as String),
      orElse: () => ChatMessageType.text,
    );

    if (attachment != null) {
      localPath = await _saveIncomingAttachment(attachment);
      fileName = attachment['name'] as String?;
    }

    return ChatMessage(
      id: packet['id'] as String,
      chatId: packet['chatId'] as String,
      senderPeerId: packet['senderPeerId'] as String,
      senderName: packet['senderName'] as String? ?? 'Peer',
      type: type,
      content: packet['content'] as String?,
      replyToId: packet['replyToId'] as String?,
      localPath: localPath,
      fileName: fileName,
      createdAt: DateTime.parse(packet['createdAt'] as String),
      isRead: false,
    );
  }

  Future<void> markChatAsRead(String chatId) async {
    final unreadIncoming = _messages
        .where(
          (m) => m.chatId == chatId && m.senderPeerId != myPeerId && !m.isRead,
        )
        .toList();
    if (unreadIncoming.isEmpty) return;
    final readAt = DateTime.now();
    for (final m in unreadIncoming) {
      await _markMessageRead(m.id, readAt, notify: false);
      if (!readReceiptsEnabled) continue;
      final endpointId = peerById[m.senderPeerId]?.endpointId;
      if (endpointId == null) continue;
      await _sendPacket(endpointId, {
        'type': 'message_read',
        'chatId': chatId,
        'messageId': m.id,
        'readAt': readAt.toIso8601String(),
      });
    }
    notifyListeners();
  }

  Future<void> _markMessageRead(
    String messageId,
    DateTime readAt, {
    bool notify = true,
  }) async {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final old = _messages[idx];
    if (old.isRead) return;
    final updated = old.copyWithRead(isRead: true, readAt: readAt);
    _messages[idx] = updated;
    await db.updateMessageReadState(messageId, readAt);
    if (notify) notifyListeners();
  }

  ChatMessageType _toMessageType(ChatMediaType t) {
    return switch (t) {
      ChatMediaType.image => ChatMessageType.image,
      ChatMediaType.video => ChatMessageType.video,
      ChatMediaType.audio => ChatMessageType.audio,
      ChatMediaType.file => ChatMessageType.file,
    };
  }

  Future<String> _saveIncomingAttachment(
    Map<String, dynamic> attachment,
  ) async {
    final bytes = base64Decode(attachment['data'] as String);
    final dir = await getApplicationDocumentsDirectory();
    final mediaDir = Directory(p.join(dir.path, 'media'));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    final ext = (attachment['ext'] as String?) ?? '';
    final name = '${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4()}$ext';
    final out = File(p.join(mediaDir.path, name));
    await out.writeAsBytes(bytes, flush: true);
    return out.path;
  }

  Future<String> _copyToStorage(String filePath) async {
    final dir = await getApplicationDocumentsDirectory();
    final mediaDir = Directory(p.join(dir.path, 'media'));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    final out = File(
      p.join(
        mediaDir.path,
        '${DateTime.now().millisecondsSinceEpoch}_${p.basename(filePath)}',
      ),
    );
    await File(filePath).copy(out.path);
    return out.path;
  }

  Future<void> _insertMessage(
    ChatMessage message, {
    bool notifyIncoming = false,
  }) async {
    _messages.removeWhere((m) => m.id == message.id);
    _messages.add(message);
    await db.insertMessage(message);

    final chat = chatById(message.chatId);
    if (chat != null) {
      final updated = chat.copyWith(
        lastMessagePreview: message.textPreview,
        updatedAt: message.createdAt,
      );
      _replaceChat(updated);
      await db.upsertChat(updated);
    }

    if (notifyIncoming && message.senderPeerId != myPeerId) {
      await notifications.showIncomingMessage(
        chatId: message.chatId,
        sender: message.senderName,
        preview: message.textPreview,
      );
    }

    notifyListeners();
  }

  void _replaceChat(ChatSummary chat) {
    final idx = chats.indexWhere((e) => e.id == chat.id);
    if (idx < 0) {
      chats.add(chat);
    } else {
      chats[idx] = chat;
    }
    chats.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  String _directChatId(String otherPeerId) {
    final ids = [myPeerId, otherPeerId]..sort();
    return 'dm_${ids.join('_')}';
  }

  Future<void> _loadFromDb() async {
    chats
      ..clear()
      ..addAll(await db.getChats());
    _messages
      ..clear()
      ..addAll(await db.getMessages());
    final peers = await db.getPeers();
    _outgoingQueue
      ..clear()
      ..addAll(await db.getOutgoingQueue());
    peerById
      ..clear()
      ..addEntries(peers.map((e) => MapEntry(e.peerId, e)));
    notifyListeners();
  }
}

class NotificationService {
  final _plugin = FlutterLocalNotificationsPlugin();
  final _chatOpenCtrl = StreamController<String?>.broadcast();

  Stream<String?> get onChatOpen => _chatOpenCtrl.stream;

  Future<void> init() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidInit);

    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (res) {
        final payload = res.payload;
        if (payload != null && payload.startsWith('chat:')) {
          _chatOpenCtrl.add(payload.substring(5));
        }
      },
    );

    const channel = AndroidNotificationChannel(
      'chat_messages',
      'Chat messages',
      description: 'Incoming chat messages',
      importance: Importance.high,
    );
    const pingChannel = AndroidNotificationChannel(
      'chat_ping',
      'Chat pings',
      description: 'Urgent pings from contacts',
      importance: Importance.max,
      playSound: true,
    );
    const requestChannel = AndroidNotificationChannel(
      'chat_requests',
      'Connection requests',
      description: 'Incoming chat connection requests',
      importance: Importance.high,
      playSound: true,
    );
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(channel);
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(pingChannel);
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(requestChannel);

    final launch = await _plugin.getNotificationAppLaunchDetails();
    final payload = launch?.notificationResponse?.payload;
    if (payload != null && payload.startsWith('chat:')) {
      _chatOpenCtrl.add(payload.substring(5));
    }
  }

  Future<void> showIncomingMessage({
    required String chatId,
    required String sender,
    required String preview,
  }) async {
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'chat_messages',
        'Chat messages',
        channelDescription: 'Incoming chat messages',
        importance: Importance.max,
        priority: Priority.high,
      ),
    );
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      sender,
      preview,
      details,
      payload: 'chat:$chatId',
    );
  }

  Future<void> showPingAlert({
    required String chatId,
    required String sender,
  }) async {
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'chat_ping',
        'Chat pings',
        channelDescription: 'Urgent pings from contacts',
        importance: Importance.max,
        priority: Priority.max,
        playSound: true,
        category: AndroidNotificationCategory.call,
        visibility: NotificationVisibility.public,
      ),
    );
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      '🔔 Ping from $sender',
      'Tap to open chat',
      details,
      payload: 'chat:$chatId',
    );
  }

  Future<void> showConnectionRequestAlert({
    required String sender,
    required String message,
  }) async {
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'chat_requests',
        'Connection requests',
        channelDescription: 'Incoming chat connection requests',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        visibility: NotificationVisibility.public,
      ),
    );
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'Connection request from $sender',
      message.isEmpty ? 'Tap to review the request in ANONY.' : message,
      details,
    );
  }
}

class LocalDb {
  LocalDb(this.db);

  final Database db;

  static Future<LocalDb> create() async {
    final path = p.join(await getDatabasesPath(), 'nearby_chat.db');
    final database = await openDatabase(
      path,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE settings(
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE peers(
            peer_id TEXT PRIMARY KEY,
            endpoint_id TEXT,
            name TEXT NOT NULL,
            connected INTEGER NOT NULL,
            last_seen TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE chats(
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            is_group INTEGER NOT NULL,
            member_ids TEXT NOT NULL,
            last_preview TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE messages(
            id TEXT PRIMARY KEY,
            chat_id TEXT NOT NULL,
            sender_peer_id TEXT NOT NULL,
            sender_name TEXT NOT NULL,
            type TEXT NOT NULL,
            content TEXT,
            reply_to_id TEXT,
            local_path TEXT,
            file_name TEXT,
            created_at TEXT NOT NULL,
            is_read INTEGER NOT NULL DEFAULT 0,
            read_at TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE outgoing_queue(
            id TEXT PRIMARY KEY,
            chat_id TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS outgoing_queue(
              id TEXT PRIMARY KEY,
              chat_id TEXT NOT NULL,
              payload_json TEXT NOT NULL,
              created_at TEXT NOT NULL
            )
          ''');
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE messages ADD COLUMN is_read INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute('ALTER TABLE messages ADD COLUMN read_at TEXT');
        }
      },
    );
    return LocalDb(database);
  }

  Future<String> getOrCreateSetting(String key, String defaultValue) async {
    final existing = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return existing.first['value'] as String;
    }
    await setSetting(key, defaultValue);
    return defaultValue;
  }

  Future<void> setSetting(String key, String value) async {
    await db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> upsertPeer(PeerConnection peer) async {
    await db.insert('peers', {
      'peer_id': peer.peerId,
      'endpoint_id': peer.endpointId,
      'name': peer.name,
      'connected': peer.connected ? 1 : 0,
      'last_seen': peer.lastSeen.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<PeerConnection>> getPeers() async {
    final rows = await db.query('peers');
    return rows
        .map(
          (r) => PeerConnection(
            peerId: r['peer_id'] as String,
            endpointId: r['endpoint_id'] as String?,
            name: r['name'] as String,
            connected: (r['connected'] as int) == 1,
            lastSeen: DateTime.parse(r['last_seen'] as String),
          ),
        )
        .toList();
  }

  Future<void> upsertChat(ChatSummary chat) async {
    await db.insert('chats', {
      'id': chat.id,
      'title': chat.title,
      'is_group': chat.isGroup ? 1 : 0,
      'member_ids': jsonEncode(chat.memberPeerIds),
      'last_preview': chat.lastMessagePreview,
      'updated_at': chat.updatedAt.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ChatSummary>> getChats() async {
    final rows = await db.query('chats', orderBy: 'updated_at DESC');
    return rows
        .map(
          (r) => ChatSummary(
            id: r['id'] as String,
            title: r['title'] as String,
            isGroup: (r['is_group'] as int) == 1,
            memberPeerIds:
                (jsonDecode(r['member_ids'] as String) as List<dynamic>)
                    .cast<String>(),
            lastMessagePreview: r['last_preview'] as String,
            updatedAt: DateTime.parse(r['updated_at'] as String),
          ),
        )
        .toList();
  }

  Future<void> insertMessage(ChatMessage message) async {
    await db.insert('messages', {
      'id': message.id,
      'chat_id': message.chatId,
      'sender_peer_id': message.senderPeerId,
      'sender_name': message.senderName,
      'type': message.type.name,
      'content': message.content,
      'reply_to_id': message.replyToId,
      'local_path': message.localPath,
      'file_name': message.fileName,
      'created_at': message.createdAt.toIso8601String(),
      'is_read': message.isRead ? 1 : 0,
      'read_at': message.readAt?.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ChatMessage>> getMessages() async {
    final rows = await db.query('messages');
    return rows
        .map(
          (r) => ChatMessage(
            id: r['id'] as String,
            chatId: r['chat_id'] as String,
            senderPeerId: r['sender_peer_id'] as String,
            senderName: r['sender_name'] as String,
            type: ChatMessageType.values.firstWhere(
              (e) => e.name == (r['type'] as String),
              orElse: () => ChatMessageType.text,
            ),
            content: r['content'] as String?,
            replyToId: r['reply_to_id'] as String?,
            localPath: r['local_path'] as String?,
            fileName: r['file_name'] as String?,
            createdAt: DateTime.parse(r['created_at'] as String),
            isRead: ((r['is_read'] as int?) ?? 0) == 1,
            readAt: (r['read_at'] as String?) == null
                ? null
                : DateTime.parse(r['read_at'] as String),
          ),
        )
        .toList();
  }

  Future<void> updateMessageReadState(String messageId, DateTime readAt) async {
    await db.update(
      'messages',
      {'is_read': 1, 'read_at': readAt.toIso8601String()},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<void> markMessagesRead(List<String> ids, DateTime readAt) async {
    if (ids.isEmpty) return;
    final placeholders = List.filled(ids.length, '?').join(', ');
    await db.rawUpdate(
      'UPDATE messages SET is_read = 1, read_at = ? WHERE id IN ($placeholders)',
      [readAt.toIso8601String(), ...ids],
    );
  }

  Future<void> insertOutgoingQueue(OutgoingQueueItem item) async {
    await db.insert('outgoing_queue', {
      'id': item.id,
      'chat_id': item.chatId,
      'payload_json': item.payloadJson,
      'created_at': item.createdAt.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteOutgoingQueue(String id) async {
    await db.delete('outgoing_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<OutgoingQueueItem>> getOutgoingQueue() async {
    final rows = await db.query('outgoing_queue', orderBy: 'created_at ASC');
    return rows
        .map(
          (r) => OutgoingQueueItem(
            id: r['id'] as String,
            chatId: r['chat_id'] as String,
            payloadJson: r['payload_json'] as String,
            createdAt: DateTime.parse(r['created_at'] as String),
          ),
        )
        .toList();
  }

  Future<void> clearChatMessages(String chatId) async {
    await db.delete('messages', where: 'chat_id = ?', whereArgs: [chatId]);
  }

  Future<void> clearChatMessagesOlderThan(
    String chatId,
    DateTime cutoff,
  ) async {
    await db.delete(
      'messages',
      where: 'chat_id = ? AND created_at < ?',
      whereArgs: [chatId, cutoff.toIso8601String()],
    );
  }
}

class DiscoveredPeer {
  DiscoveredPeer({
    required this.endpointId,
    required this.name,
    required this.serviceId,
  });

  final String endpointId;
  final String name;
  final String serviceId;
}

class PeerConnection {
  PeerConnection({
    required this.peerId,
    required this.endpointId,
    required this.name,
    required this.connected,
    required this.lastSeen,
  });

  final String peerId;
  final String? endpointId;
  final String name;
  final bool connected;
  final DateTime lastSeen;

  PeerConnection copyWith({
    String? endpointId,
    String? name,
    bool? connected,
    DateTime? lastSeen,
  }) {
    return PeerConnection(
      peerId: peerId,
      endpointId: endpointId ?? this.endpointId,
      name: name ?? this.name,
      connected: connected ?? this.connected,
      lastSeen: lastSeen ?? this.lastSeen,
    );
  }
}

class PendingOutgoingIntro {
  PendingOutgoingIntro({
    required this.endpointId,
    required this.introMessage,
    required this.introPhotoPath,
  });

  final String endpointId;
  final String introMessage;
  final String? introPhotoPath;
}

class IncomingInvite {
  IncomingInvite({
    required this.endpointId,
    required this.fromPeerId,
    required this.fromName,
    required this.message,
    this.photoPath,
  });

  final String endpointId;
  final String fromPeerId;
  final String fromName;
  final String message;
  final String? photoPath;
}

class ChatSummary {
  ChatSummary({
    required this.id,
    required this.title,
    required this.isGroup,
    required this.memberPeerIds,
    required this.lastMessagePreview,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final bool isGroup;
  final List<String> memberPeerIds;
  final String lastMessagePreview;
  final DateTime updatedAt;

  ChatSummary copyWith({
    String? title,
    bool? isGroup,
    List<String>? memberPeerIds,
    String? lastMessagePreview,
    DateTime? updatedAt,
  }) {
    return ChatSummary(
      id: id,
      title: title ?? this.title,
      isGroup: isGroup ?? this.isGroup,
      memberPeerIds: memberPeerIds ?? this.memberPeerIds,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

enum ChatMessageType { text, image, video, audio, file }

enum ChatMediaType { image, video, audio, file }

class OutgoingQueueItem {
  OutgoingQueueItem({
    required this.id,
    required this.chatId,
    required this.payloadJson,
    required this.createdAt,
  });

  final String id;
  final String chatId;
  final String payloadJson;
  final DateTime createdAt;
}

class TransferProgress {
  TransferProgress({
    required this.sentBytes,
    required this.totalBytes,
    required this.done,
    required this.failed,
  });

  final int sentBytes;
  final int totalBytes;
  final bool done;
  final bool failed;
}

class OutgoingTransferContext {
  OutgoingTransferContext({
    required this.messageId,
    required this.endpointId,
    required this.totalBytes,
  });

  final String messageId;
  final String endpointId;
  final int totalBytes;
}

class PendingIncomingFile {
  PendingIncomingFile({
    required this.endpointId,
    required this.payloadId,
    required this.filePath,
  });

  final String endpointId;
  final int payloadId;
  final String filePath;
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.chatId,
    required this.senderPeerId,
    required this.senderName,
    required this.type,
    required this.createdAt,
    this.content,
    this.replyToId,
    this.localPath,
    this.fileName,
    this.isRead = false,
    this.readAt,
  });

  final String id;
  final String chatId;
  final String senderPeerId;
  final String senderName;
  final ChatMessageType type;
  final String? content;
  final String? replyToId;
  final String? localPath;
  final String? fileName;
  final DateTime createdAt;
  final bool isRead;
  final DateTime? readAt;

  ChatMessage copyWithRead({required bool isRead, DateTime? readAt}) {
    return ChatMessage(
      id: id,
      chatId: chatId,
      senderPeerId: senderPeerId,
      senderName: senderName,
      type: type,
      createdAt: createdAt,
      content: content,
      replyToId: replyToId,
      localPath: localPath,
      fileName: fileName,
      isRead: isRead,
      readAt: readAt ?? this.readAt,
    );
  }

  String get textPreview {
    switch (type) {
      case ChatMessageType.text:
        return content ?? '';
      case ChatMessageType.image:
        return '[Image]';
      case ChatMessageType.video:
        return '[Video]';
      case ChatMessageType.audio:
        return '[Audio]';
      case ChatMessageType.file:
        return '[File] ${fileName ?? ''}';
    }
  }
}
