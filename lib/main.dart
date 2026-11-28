import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

const String kGeminiApiKey = String.fromEnvironment('KodoKey');
const String kGeminiChatModel = 'gemini-3.8-flash';
const String kNanoBananaModel = 'gemini-2.5-flash-image';
const String kApiHost = '://googleapis.com';

void main() => runApp(const KodoAIApp());

enum AIModel { gemini38, nanoBanana }

class ChatMessage {
  final bool isUser;
  final String text;
  final DateTime timestamp;
  final AIModel? modelUsed;
  final Uint8List? imageBytes;
  final String? imageFileName;
  final String? imageFileSize;

  ChatMessage({
    required this.isUser,
    required this.text,
    required this.timestamp,
    this.modelUsed,
    this.imageBytes,
    this.imageFileName,
    this.imageFileSize,
  });
}

class ChatSession {
  final String id;
  String title;
  final List<ChatMessage> messages;
  final Color badgeColor;
  final IconData badgeIcon;

  ChatSession({
    required this.id,
    required this.title,
    required this.messages,
    required this.badgeColor,
    required this.badgeIcon,
  });
}

class KodoAIApp extends StatelessWidget {
  const KodoAIApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KodoAI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF141416),
        canvasColor: const Color(0xFF1A1A1D),
        colorScheme: const ColorScheme.dark(primary: Colors.white, surface: Color(0xFF1E1E22)),
      ),
      home: const ChatWorkspaceScreen(),
    );
  }
}

class ChatWorkspaceScreen extends StatefulWidget {
  const ChatWorkspaceScreen({super.key});
  @override
  State<ChatWorkspaceScreen> createState() => _ChatWorkspaceScreenState();
}

class _ChatWorkspaceScreenState extends State<ChatWorkspaceScreen> {
  final _promptController = TextEditingController();
  final _scrollController = ScrollController();
  final _picker = ImagePicker();

  AIModel _selectedModel = AIModel.gemini38;
  bool _isSidebarOpenOnTablet = true;
  bool _isLoading = false;

  Uint8List? _pendingImageBytes;
  String? _pendingImageName;
  String? _pendingImageSize;
  String _pendingImageMime = 'image/jpeg';

  late List<ChatSession> _sessions;
  late ChatSession _activeSession;

  @override
  void initState() {
    super.initState();
    _sessions = [
      ChatSession(
        id: '1',
        title: 'New Chat',
        messages: [],
        badgeColor: const Color(0xFF4A6FA5),
        badgeIcon: Icons.auto_awesome,
      ),
    ];
    _activeSession = _sessions.first;
  }

  void _createNewChat() {
    const colors = [Color(0xFF4A6FA5), Color(0xFFD97757), Color(0xFF6B7FD7), Color(0xFF568259)];
    const icons = [Icons.auto_awesome, Icons.palette_outlined, Icons.chat_bubble_outline, Icons.bolt];
    final idx = _sessions.length % colors.length;
    final s = ChatSession(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: 'New Chat',
      messages: [],
      badgeColor: colors[idx],
      badgeIcon: icons[idx],
    );
    setState(() {
      _sessions.insert(0, s);
      _activeSession = s;
      _clearPending();
    });
  }

  void _clearPending() {
    _pendingImageBytes = null;
    _pendingImageName = null;
    _pendingImageSize = null;
    _pendingImageMime = 'image/jpeg';
  }

  String _formatBytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / 1048576).toStringAsFixed(1)} MB';
  }

  Future<void> _pickImage() async {
    try {
      final file = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 2048, imageQuality: 90);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final lower = file.name.toLowerCase();
      setState(() {
        _pendingImageBytes = bytes;
        _pendingImageName = file.name;
        _pendingImageSize = _formatBytes(bytes.length);
        _pendingImageMime = lower.endsWith('.png') ? 'image/png' : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      });
    } catch (e) {
      _toast('Could not pick image: $e');
    }
  }

  Future<void> _downloadImage(Uint8List bytes) async {
    try {
      if (!await Gal.hasAccess() && !await Gal.requestAccess()) {
        _toast('Gallery permission denied.');
        return;
      }
      await Gal.putImageBytes(bytes, name: 'kodoai_${DateTime.now().millisecondsSinceEpoch}');
      _toast('Saved to Photos / Gallery');
    } catch (e) {
      _toast('Save failed: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg, style: const TextStyle(color: Colors.white)), backgroundColor: const Color(0xFF2C2C32)),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _sendMessage() async {
    final text = _promptController.text.trim();
    if ((text.isEmpty && _pendingImageBytes == null) || _isLoading) return;
    final imgBytes = _pendingImageBytes, imgName = _pendingImageName, imgSize = _pendingImageSize, imgMime = _pendingImageMime;
    final model = _selectedModel;

    setState(() {
      if (_activeSession.messages.isEmpty) {
        _activeSession.title = text.isNotEmpty ? (text.length > 26 ? '${text.substring(0, 26)}...' : text) : (imgName ?? 'Image Prompt');
      }
      _activeSession.messages.add(ChatMessage(
        isUser: true,
        text: text,
        timestamp: DateTime.now(),
        imageBytes: imgBytes,
        imageFileName: imgName,
        imageFileSize: imgSize,
      ));
      _promptController.clear();
      _clearPending();
      _isLoading = true;
    });
    _scrollToBottom();

    try {
      final isChat = model == AIModel.gemini38;
      final modelId = isChat ? kGeminiChatModel : kNanoBananaModel;
      final uri = Uri.https(kApiHost, '/v1beta/models/$modelId:generateContent');
      final parts = <Map<String, dynamic>>[];
      if (imgBytes != null) {
        parts.add({'inline_data': {'mime_type': imgMime, 'data': base64Encode(imgBytes)}});
      }
      parts.add({'text': text.isNotEmpty ? text : (isChat ? 'Analyze and describe this image.' : 'Reimagine this image artistically')});

      final body = <String, dynamic>{'contents': [{'role': 'user', 'parts': parts}]};
      if (!isChat) body['generationConfig'] = {'responseModalities': ['TEXT', 'IMAGE']};

      final res = await http.post(uri, headers: {'Content-Type': 'application/json', 'x-goog-api-key': kGeminiApiKey}, body: jsonEncode(body));
      final data = jsonDecode(res.body);
      if (res.statusCode != 200) throw Exception(data['error']?['message'] ?? 'HTTP ${res.statusCode}');

      final cands = data['candidates'] as List?;
      String reply = '';
      Uint8List? genImg;
      if (cands != null && cands.isNotEmpty) {
        for (final p in (cands.first['content']?['parts'] as List? ?? [])) {
          if (p['text'] != null) reply += '${p['text']}\n';
          final inl = p['inlineData'] ?? p['inline_data'];
          if (inl != null && inl['data'] != null) genImg = base64Decode(inl['data'].toString());
        }
      }
      setState(() {
        _activeSession.messages.add(ChatMessage(
          isUser: false,
          text: reply.trim().isNotEmpty ? reply.trim() : (genImg != null ? 'Here is your generated image:' : 'No output returned.'),
          timestamp: DateTime.now(),
          modelUsed: model,
          imageBytes: genImg,
        ));
      });
    } catch (e) {
      setState(() {
        _activeSession.messages.add(ChatMessage(isUser: false, text: 'Error: $e', timestamp: DateTime.now(), modelUsed: model));
      });
    } finally {
      if (mounted) setState(() => _isLoading = false);
      _scrollToBottom();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 768;
    return Scaffold(
      drawer: isWide ? null : Drawer(backgroundColor: const Color(0xFF1A1A1D), child: SafeArea(child: _sidebar(true))),
      body: SafeArea(
        child: Row(
          children: [
            if (isWide && _isSidebarOpenOnTablet)
              Container(
                width: 280,
                decoration: const BoxDecoration(color: Color(0xFF1A1A1D), border: Border(right: BorderSide(color: Color(0xFF2A2A2F)))),
                child: _sidebar(false),
              ),
            Expanded(
              child: Column(
                children: [
                  _header(isWide),
                  Expanded(child: _messageList()),
                  _composer(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sidebar(bool isDrawer) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                if (!isDrawer)
                  IconButton(
                    icon: const Icon(Icons.view_sidebar_outlined, color: Colors.white70, size: 22),
                    onPressed: () => setState(() => _isSidebarOpenOnTablet = false),
                  ),
                const Text('KodoAI', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: () {
                    _createNewChat();
                    if (isDrawer) Navigator.pop(context);
                  },
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2B2B30), foregroundColor: Colors.white),
                  icon: const Icon(Icons.edit_square, size: 16),
                  label: const Text('New Chat', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _sessions.length,
              itemBuilder: (_, i) {
                final s = _sessions[i];
                final sel = s.id == _activeSession.id;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(color: sel ? const Color(0xFF2B2B30) : Colors.transparent, borderRadius: BorderRadius.circular(14)),
                  child: ListTile(
                    leading: CircleAvatar(radius: 18, backgroundColor: s.badgeColor.withValues(alpha: 0.25), child: Icon(s.badgeIcon, color: s.badgeColor, size: 18)),
                    title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: Text(s.messages.isNotEmpty ? s.messages.last.text : 'Instant chat ready...', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    onTap: () {
                      setState(() => _activeSession = s);
                      if (isDrawer) Navigator.pop(context);
                    },
                  ),
                );
              },
            ),
          ),
        ],
      );

  Widget _header(bool isWide) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Builder(
              builder: (ctx) => IconButton(
                icon: const Icon(Icons.menu, color: Colors.white70, size: 22),
                onPressed: () => isWide ? setState(() => _isSidebarOpenOnTablet = !_isSidebarOpenOnTablet) : Scaffold.of(ctx).openDrawer(),
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: const Color(0xFF242428), borderRadius: BorderRadius.circular(30), border: Border.all(color: const Color(0xFF323238))),
              child: Row(
                children: [
                  _pill('Gemini 3.8', _selectedModel == AIModel.gemini38, () => setState(() => _selectedModel = AIModel.gemini38)),
                  _pill('Nano Banana', _selectedModel == AIModel.nanoBanana, () => setState(() => _selectedModel = AIModel.nanoBanana)),
                ],
              ),
            ),
            const Spacer(),
            const SizedBox(width: 40),
          ],
        ),
      );

  Widget _pill(String label, bool active, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(color: active ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(24)),
          child: Row(
            children: [
              Text(label, style: TextStyle(color: active ? Colors.black : Colors.white70, fontWeight: FontWeight.w600, fontSize: 13)),
              if (active) ...[const SizedBox(width: 4), const Icon(Icons.keyboard_arrow_down, size: 16, color: Colors.black87)],
            ],
          ),
        ),
      );

  Widget _messageList() {
    if (_activeSession.messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('KodoAI', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              _selectedModel == AIModel.gemini38 ? 'Chat or upload an image with Gemini 3.8' : 'Describe an image to generate with Nano Banana',
              style: const TextStyle(color: Colors.white60, fontSize: 15),
            ),
          ],
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          itemCount: _activeSession.messages.length + (_isLoading ? 1 : 0),
          itemBuilder: (_, i) {
            if (_isLoading && i == _activeSession.messages.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)),
                    const SizedBox(width: 10),
                    Text(_selectedModel == AIModel.nanoBanana ? 'Nano Banana is generating image...' : 'Gemini 3.8 is thinking...', style: const TextStyle(color: Colors.white60, fontSize: 13)),
                  ],
                ),
              );
            }
            final m = _activeSession.messages[i];
            final time = DateFormat('h:mm a').format(m.timestamp);
            if (m.isUser) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (m.imageBytes != null)
                      Container(
                        padding: const EdgeInsets.all(8),
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(color: const Color(0xFF26262B), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFF36363D))),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(m.imageBytes!, width: 48, height: 48, fit: BoxFit.cover)),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(m.imageFileName ?? 'Image.jpg', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)),
                                Text(m.imageFileSize ?? '', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    if (m.text.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(color: const Color(0xFF2B2B30), borderRadius: BorderRadius.circular(18)),
                        child: Text(m.text, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4)),
                      ),
                    const SizedBox(height: 4),
                    Text(time, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(m.modelUsed == AIModel.nanoBanana ? 'Nano Banana' : 'Gemini 3.8', style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 6),
                      const Icon(Icons.auto_awesome, size: 14, color: Color(0xFF6495ED)),
                      const Spacer(),
                      Text(time, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (m.text.isNotEmpty) SelectableText(m.text, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.45)),
                  if (m.imageBytes != null) ...[
                    const SizedBox(height: 12),
                    Stack(
                      children: [
                        ClipRRect(borderRadius: BorderRadius.circular(16), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Image.memory(m.imageBytes!, fit: BoxFit.cover))),
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: Material(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(10),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _downloadImage(m.imageBytes!),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: Row(children: [Icon(Icons.download_rounded, color: Colors.white, size: 16), SizedBox(width: 6), Text('Download', style: TextStyle(color: Colors.white, fontSize: 13))]),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _composer() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_pendingImageBytes != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: const Color(0xFF242429), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF383840))),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(_pendingImageBytes!, width: 38, height: 38, fit: BoxFit.cover)),
                        const SizedBox(width: 10),
                        Text(_pendingImageName ?? 'Image', style: const TextStyle(color: Colors.white, fontSize: 13)),
                        const SizedBox(width: 8),
                        GestureDetector(onTap: () => setState(_clearPending), child: const Icon(Icons.close, size: 16, color: Colors.white60)),
                      ],
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: const Color(0xFF222226), borderRadius: BorderRadius.circular(28), border: Border.all(color: const Color(0xFF34343B))),
                  child: Row(
                    children: [
                      IconButton(icon: const Icon(Icons.add, color: Colors.white70), onPressed: _pickImage),
                      Expanded(
                        child: TextField(
                          controller: _promptController,
                          style: const TextStyle(color: Colors.white, fontSize: 15),
                          maxLines: 4,
                          minLines: 1,
                          onSubmitted: (_) => _sendMessage(),
                          decoration: InputDecoration(
                            hintText: _selectedModel == AIModel.gemini38 ? 'Message Gemini 3.8...' : 'Describe image for Nano Banana...',
                            hintStyle: const TextStyle(color: Colors.white38),
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: _sendMessage,
                        child: Container(width: 36, height: 36, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: const Icon(Icons.send_rounded, color: Colors.black, size: 18)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
