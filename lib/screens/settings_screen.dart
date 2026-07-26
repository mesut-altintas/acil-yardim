// Ayarlar ekranı
// Acil kişi yönetimi, mesaj şablonu, Twilio sandbox aktivasyonu, hesap

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/emergency_contact.dart';
import '../services/contact_service.dart';
import '../services/firestore_service.dart';
import '../utils/phone.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final ContactService _contactService = ContactService();
  final FirestoreService _firestoreService = FirestoreService();

  // Ayar form kontrolcüleri
  final TextEditingController _messageController = TextEditingController();
  final TextEditingController _safeMessageController = TextEditingController();
  final TextEditingController _callerNameController = TextEditingController();
  final TextEditingController _myPhoneController = TextEditingController();

  // Acil kişiler listesi
  List<EmergencyContact> _contacts = [];

  bool _isSaving = false;
  bool _abShutterEnabled = false;
  bool _isDeleting = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadContacts();
  }

  Future<void> _loadSettings() async {
    final settings = await _firestoreService.getSettings();
    _messageController.text = settings['message'] ?? '';
    _safeMessageController.text = settings['safeMessage'] ?? '';
    _callerNameController.text = settings['callerName'] ?? '';
    _myPhoneController.text = settings['myPhone'] ?? '';
    if (mounted) setState(() => _abShutterEnabled = settings['abShutterEnabled'] ?? false);
  }

  Future<void> _loadContacts() async {
    _firestoreService.watchContacts().listen((contacts) {
      if (mounted) setState(() => _contacts = contacts);
    });
  }

  // ─────────────────────────────────────────────
  // Ayarları kaydet
  // ─────────────────────────────────────────────
  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);
    try {
      final myPhone = _myPhoneController.text.trim();
      await _firestoreService.updateSettings({
        'message': _messageController.text.trim(),
        'safeMessage': _safeMessageController.text.trim(),
        'callerName': _callerNameController.text.trim(),
        'myPhone': myPhone,
        'abShutterEnabled': _abShutterEnabled,
      });

      // Telefon numarası varsa FCM token ile registry'ye yaz
      if (myPhone.isNotEmpty) {
        final fcmToken = await _getFcmToken();
        if (fcmToken != null) {
          await _firestoreService.registerPhoneWithFcmToken(myPhone, fcmToken);
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ayarlar kaydedildi'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Hata: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ─────────────────────────────────────────────
  // Kişi ekleme seçeneği sun
  // ─────────────────────────────────────────────
  Future<void> _addContact() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kişi Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.contacts),
              title: const Text('Rehberden Seç'),
              onTap: () => Navigator.pop(ctx, 'contacts'),
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Manuel Gir'),
              onTap: () => Navigator.pop(ctx, 'manual'),
            ),
          ],
        ),
      ),
    );

    if (choice == 'contacts') {
      await _addFromContacts();
    } else if (choice == 'manual') {
      await _addManually();
    }
  }

  Future<void> _addFromContacts() async {
    try {
      final phoneContact = await _contactService.pickContact();
      if (phoneContact == null) return;

      // Telefon numarası yoksa hata göster
      if (phoneContact.phones.isEmpty) {
        if (mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Telefon Numarası Bulunamadı'),
              content: const Text(
                'Bu kişi için telefon numarası alınamadı.\n\n'
                'Kişiyi manuel olarak ekleyebilirsiniz.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Tamam'),
                ),
              ],
            ),
          );
        }
        return;
      }

      // Numara seçimi — tek numara olsa bile kullanıcı onaylasın
      final selectedPhone = await showDialog<String>(
        context: context,
        builder: (ctx) => _PhonePickerDialog(
          contactName: phoneContact.displayName,
          phones:
              phoneContact.phones.map((p) => {'number': p.number, 'label': p.label.name}).toList(),
        ),
      );
      if (selectedPhone == null) return; // İptal

      final selectedChannels = await showDialog<List<ContactChannel>>(
        context: context,
        builder: (ctx) => _ChannelPickerDialog(contactName: phoneContact.displayName),
      );

      if (selectedChannels == null || selectedChannels.isEmpty) return;

      await _contactService.saveContactFromPhone(
        phoneContact,
        channels: selectedChannels,
        selectedPhone: selectedPhone,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${phoneContact.displayName} eklendi'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        if (e.toString().contains('SETTINGS_REQUIRED')) {
          _showContactsPermissionDialog();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Kişi eklenemedi: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  void _showContactsPermissionDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rehber İzni Gerekli'),
        content: const Text(
          'Rehber erişimi daha önce reddedildi. '
          'Ayarlar\'dan "Rehber" iznini açmanız gerekiyor.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              openAppSettings();
            },
            child: const Text('Ayarları Aç'),
          ),
        ],
      ),
    );
  }

  Future<void> _addManually() async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Manuel Kişi Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Ad Soyad'),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: phoneController,
              decoration: const InputDecoration(
                labelText: 'Telefon',
                hintText: '+905XXXXXXXXX',
              ),
              keyboardType: TextInputType.phone,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Devam'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final name = nameController.text.trim();
    final phone = normalizePhone(phoneController.text);

    if (name.isEmpty || phone.isEmpty) return;

    final selectedChannels = await showDialog<List<ContactChannel>>(
      context: context,
      builder: (ctx) => _ChannelPickerDialog(contactName: name),
    );

    if (selectedChannels == null || selectedChannels.isEmpty) return;

    try {
      await _firestoreService.addContact(EmergencyContact(
        id: '',
        name: name,
        phone: phone,
        channels: selectedChannels,
      ));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$name eklendi'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Hata: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // ─────────────────────────────────────────────
  // Kişiyi sil
  // ─────────────────────────────────────────────
  Future<void> _toggleContactEnabled(EmergencyContact contact, bool value) async {
    setState(() {
      final i = _contacts.indexWhere((c) => c.id == contact.id);
      if (i != -1) _contacts[i] = _contacts[i].copyWith(isEnabled: value);
    });
    await _contactService.updateContact(contact.id, {'isEnabled': value});
  }

  Future<void> _deleteContact(EmergencyContact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kişiyi Sil'),
        content: Text('${contact.name} acil kişi listesinden silinsin mi?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('İptal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _contactService.deleteContact(contact.id);
    }
  }

  // ─────────────────────────────────────────────
  // Kanal düzenleme
  // ─────────────────────────────────────────────
  Future<void> _editChannels(EmergencyContact contact) async {
    final selectedChannels = await showDialog<List<ContactChannel>>(
      context: context,
      builder: (ctx) => _ChannelPickerDialog(
        contactName: contact.name,
        initialChannels: contact.channels,
      ),
    );

    if (selectedChannels != null) {
      await _contactService.updateContactChannels(contact.id, selectedChannels);
    }
  }

  Future<void> _editPhone(EmergencyContact contact) async {
    final controller = TextEditingController(text: contact.phone);
    final newPhone = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${contact.name} — Numara'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.phone,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '+905xxxxxxxxx',
            helperText: 'E.164 formatında girin (+90 ile başlayan)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );

    if (newPhone == null) return; // iptal edildi

    // Elle girilen numara da E.164'e çevrilmeli — aksi halde Twilio,
    // tel: URI'si ve phoneRegistry araması bozuk numarayla çalışır.
    final normalized = normalizePhone(newPhone);
    if (normalized.isEmpty || normalized == contact.phone) return;

    await _firestoreService.updateContactFull(
      contact.copyWith(phone: normalized),
    );
  }

  // ─────────────────────────────────────────────
  // Twilio Sandbox aktivasyon linkini aç
  // ─────────────────────────────────────────────
  Future<void> _openTwilioSandbox() async {
    // WhatsApp sandbox aktivasyonu için Twilio join linki
    final Uri waUri = Uri.parse('https://wa.me/+14155238886?text=join%20battle-figure');
    if (await canLaunchUrl(waUri)) {
      await launchUrl(waUri, mode: LaunchMode.externalApplication);
    }
  }

  // ─────────────────────────────────────────────
  // Google ile giriş/çıkış
  // ─────────────────────────────────────────────
  Future<String?> _getFcmToken() async {
    try {
      return await FirebaseMessaging.instance.getToken();
    } catch (_) {
      return null;
    }
  }

  Future<void> _signOut() async {
    await GoogleSignIn().signOut();
    await FirebaseAuth.instance.signOut();
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text('Hesabı Sil', style: TextStyle(color: Colors.white)),
        content: const Text(
          'Hesabınız ve tüm verileriniz kalıcı olarak silinecek. Bu işlem geri alınamaz.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('İptal', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sil', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    // Firebase, hesap silme gibi hassas işlemler için yakın zamanda giriş
    // yapılmış olmasını ister. Önce kimliği tazele — aksi halde veriler
    // silindikten sonra user.delete() 'requires-recent-login' ile patlar ve
    // kullanıcı verisiz ama hesabı duran bir durumda kalır.
    setState(() => _isDeleting = true);
    final reauthenticated = await _reauthenticate(user);
    if (!mounted) return;
    if (!reauthenticated) {
      setState(() => _isDeleting = false);
      return;
    }

    try {
      // Firestore verilerini sil
      final uid = user.uid;
      final db = FirebaseFirestore.instance;

      // Telefon numarasını phoneRegistry'den sil
      final settings =
          await db.collection('users').doc(uid).collection('settings').doc('main').get();
      final phone = settings.data()?['phone'] as String?;
      if (phone != null && phone.isNotEmpty) {
        await db.collection('phoneRegistry').doc(phone).delete();
      }

      // Alt koleksiyonları sil
      final collections = ['settings', 'contacts', 'triggerLogs', 'receivedAlerts'];
      for (final col in collections) {
        final snap = await db.collection('users').doc(uid).collection(col).get();
        for (final doc in snap.docs) {
          await doc.reference.delete();
        }
      }

      // Ana kullanıcı dokümanını sil
      await db.collection('users').doc(uid).delete();

      // Firebase Auth hesabını sil
      await GoogleSignIn().signOut();
      await user.delete();

      if (mounted) {
        setState(() => _isDeleting = false);
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isDeleting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Hata: $e')),
        );
      }
    }
  }

  /// Hesap silmeden önce kimliği tazeler.
  /// Kullanıcının giriş sağlayıcısına göre yeniden doğrulama akışını çalıştırır.
  /// Kullanıcı iptal ederse veya doğrulama başarısız olursa `false` döner.
  Future<bool> _reauthenticate(User user) async {
    final providerId = user.providerData.isNotEmpty ? user.providerData.first.providerId : null;

    try {
      switch (providerId) {
        case 'google.com':
          final googleUser = await GoogleSignIn().signIn();
          if (googleUser == null) return false; // kullanıcı iptal etti
          final googleAuth = await googleUser.authentication;
          await user.reauthenticateWithCredential(
            GoogleAuthProvider.credential(
              accessToken: googleAuth.accessToken,
              idToken: googleAuth.idToken,
            ),
          );
          return true;

        case 'apple.com':
          final appleCredential = await SignInWithApple.getAppleIDCredential(
            scopes: [AppleIDAuthorizationScopes.email],
          );
          await user.reauthenticateWithCredential(
            OAuthProvider('apple.com').credential(
              idToken: appleCredential.identityToken,
              accessToken: appleCredential.authorizationCode,
            ),
          );
          return true;

        case 'password':
          final password = await _askPassword();
          if (password == null || password.isEmpty) return false;
          await user.reauthenticateWithCredential(
            EmailAuthProvider.credential(
              email: user.email!,
              password: password,
            ),
          );
          return true;

        default:
          // Bilinmeyen sağlayıcı — doğrulamayı atla, hata user.delete()'te yakalanır
          return true;
      }
    } on FirebaseAuthException catch (e) {
      _showAuthError(
        e.code == 'wrong-password' || e.code == 'invalid-credential'
            ? 'Şifre hatalı.'
            : 'Kimlik doğrulama başarısız: ${e.message ?? e.code}',
      );
      return false;
    } catch (_) {
      _showAuthError('Kimlik doğrulama tamamlanamadı.');
      return false;
    }
  }

  /// E-posta/şifre ile giriş yapmış kullanıcıdan şifresini ister.
  Future<String?> _askPassword() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text('Şifrenizi Girin', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Şifre',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('İptal', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Onayla', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _showAuthError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Ayarlar',
          style: TextStyle(color: Colors.white),
        ),
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          // Kaydet butonu
          TextButton(
            onPressed: _isSaving ? null : _saveSettings,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text(
                    'Kaydet',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ── Acil mesaj şablonu ──
          _SectionHeader(title: 'Acil Mesaj', icon: Icons.message),
          const SizedBox(height: 8),
          _DarkTextField(
            controller: _messageController,
            hint: 'ACİL YARDIM! Yardıma ihtiyacım var.',
            maxLines: 3,
            label: 'Mesaj şablonu',
          ),
          const SizedBox(height: 8),
          _DarkTextField(
            controller: _callerNameController,
            hint: 'Ad Soyad',
            label: 'Adınız (mesajlarda kullanılır)',
          ),
          const SizedBox(height: 8),
          _DarkTextField(
            controller: _myPhoneController,
            hint: '+905XXXXXXXXX',
            label: 'Kendi telefon numaram (FCM bildirimi için)',
            keyboardType: TextInputType.phone,
          ),

          const SizedBox(height: 24),

          // ── Güvendeyim mesaj şablonu ──
          _SectionHeader(title: 'Güvendeyim Mesajı', icon: Icons.check_circle),
          const SizedBox(height: 8),
          _DarkTextField(
            controller: _safeMessageController,
            hint: 'Güvendeyim, endişelenmeyin.',
            maxLines: 3,
            label: 'Güvendeyim mesaj şablonu',
          ),

          const SizedBox(height: 24),

          // ── AB Shutter 3 ──
          _SectionHeader(title: 'AB Shutter 3', icon: Icons.bluetooth),
          const SizedBox(height: 8),
          // Material kullanılıyor çünkü ListTile dokunma dalgasını en yakın
          // Material üzerine çiziyor; araya arka planlı bir Container girerse
          // efekt görünmez olur (Flutter debug modunda bunu assert ile uyarır).
          Material(
            color: Colors.white10,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  value: _abShutterEnabled,
                  onChanged: (val) async {
                    setState(() => _abShutterEnabled = val);
                    await _firestoreService.updateSettings({'abShutterEnabled': val});
                  },
                  title: const Text('AB Shutter 3 ile tetikleme',
                      style: TextStyle(color: Colors.white)),
                  subtitle: Text(
                    _abShutterEnabled
                        ? 'Aktif — ses tuşu ile tetiklenebilir'
                        : 'Pasif — yalnızca ekran butonu çalışır',
                    style: TextStyle(
                      color: _abShutterEnabled ? Colors.greenAccent : Colors.white38,
                      fontSize: 12,
                    ),
                  ),
                  activeColor: const Color(0xFFE63946),
                ),
                if (_abShutterEnabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, size: 14, color: Colors.amber),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            Platform.isIOS
                                ? 'Kilitli ekranda çalışması için arka planda sessiz ses çalar.'
                                : 'Kilitli ekranda çalışması için Erişilebilirlik Servisi gereklidir.',
                            style: const TextStyle(color: Colors.amber, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // ── Acil kişiler ──
          Row(
            children: [
              const _SectionHeader(title: 'Acil Kişiler', icon: Icons.contacts),
              const Spacer(),
              FilledButton.icon(
                onPressed: _addContact,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Ekle'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFE63946),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Kişi sayısı uyarısı
          if (_contacts.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.orange.withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.orange.withOpacity(0.3)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber, color: Colors.orange, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Acil kişi eklenmemiş. "Ekle" butonuna basarak rehberden kişi seçin.',
                      style: TextStyle(color: Colors.orange, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),

          // Sürükle-bırak kişi listesi
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _contacts.length,
            onReorder: (oldIndex, newIndex) {
              setState(() {
                if (newIndex > oldIndex) newIndex--;
                final item = _contacts.removeAt(oldIndex);
                _contacts.insert(newIndex, item);
              });
              _contactService.reorderContacts(_contacts);
            },
            itemBuilder: (ctx, i) {
              final contact = _contacts[i];
              return _ContactEditTile(
                key: ValueKey(contact.id),
                contact: contact,
                onEditChannels: () => _editChannels(contact),
                onEditPhone: () => _editPhone(contact),
                onDelete: () => _deleteContact(contact),
                onToggleEnabled: (val) => _toggleContactEnabled(contact, val),
              );
            },
          ),

          const SizedBox(height: 24),

          // ── Twilio Sandbox ──
          _SectionHeader(title: 'WhatsApp Aktivasyonu', icon: Icons.chat),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Twilio Sandbox ile WhatsApp mesajı alabilmek için her kişinin '
                  'aşağıdaki adımı tamamlaması gerekiyor:',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'WhatsApp\'tan +1 415 523 8886 numarasına\n"join battle-figure" mesajı gönder',
                    style: TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _openTwilioSandbox,
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('WhatsApp\'ta Aç'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF25D366),
                    side: const BorderSide(color: Color(0xFF25D366)),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // ── Hesap ──
          _SectionHeader(title: 'Hesap', icon: Icons.account_circle),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                // Profil fotoğrafı
                CircleAvatar(
                  backgroundImage: user?.photoURL != null ? NetworkImage(user!.photoURL!) : null,
                  child: user?.photoURL == null ? const Icon(Icons.person) : null,
                ),
                const SizedBox(width: 12),
                // Kullanıcı bilgileri
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.displayName ?? 'Kullanıcı',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        user?.email ?? '',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                // Çıkış butonu
                TextButton(
                  onPressed: _signOut,
                  child: const Text(
                    'Çıkış',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Hesabı sil butonu
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: _isDeleting ? null : _deleteAccount,
              icon: _isDeleting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.red),
                    )
                  : const Icon(Icons.delete_forever, color: Colors.red, size: 18),
              label: const Text(
                'Hesabı Sil',
                style: TextStyle(color: Colors.red),
              ),
            ),
          ),

          const SizedBox(height: 32),

          // ── İletişim ──
          const _SectionHeader(title: 'İletişim', icon: Icons.info_outline),
          const SizedBox(height: 8),
          Material(
            color: Colors.white.withOpacity(0.05),
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.language, color: Colors.white54),
                    title: const Text('Web Sitesi',
                        style: TextStyle(color: Colors.white, fontSize: 14)),
                    subtitle: const Text('www.guvendeyim.net.tr',
                        style: TextStyle(color: Color(0xFF2ECC71), fontSize: 13)),
                    onTap: () async {
                      final uri = Uri.parse('https://www.guvendeyim.net.tr');
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.email_outlined, color: Colors.white54),
                    title:
                        const Text('E-posta', style: TextStyle(color: Colors.white, fontSize: 14)),
                    subtitle: const Text('bilgi@guvendeyim.net.tr',
                        style: TextStyle(color: Color(0xFF2ECC71), fontSize: 13)),
                    onTap: () async {
                      final uri = Uri.parse('mailto:bilgi@guvendeyim.net.tr');
                      if (await canLaunchUrl(uri)) await launchUrl(uri);
                    },
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _messageController.dispose();
    _safeMessageController.dispose();
    _callerNameController.dispose();
    _myPhoneController.dispose();
    super.dispose();
  }
}

// ─────────────────────────────────────────────
// Telefon numarası seçim dialogu
// ─────────────────────────────────────────────
class _PhonePickerDialog extends StatelessWidget {
  final String contactName;
  final List<Map<String, String>> phones; // [{'number': '...', 'label': '...'}]

  const _PhonePickerDialog({
    required this.contactName,
    required this.phones,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1A1A2E),
      title: Text(
        contactName,
        style: const TextStyle(color: Colors.white, fontSize: 16),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Hangi numarayı eklemek istiyorsunuz?',
            style: TextStyle(color: Colors.white60, fontSize: 13),
          ),
          const SizedBox(height: 12),
          ...phones.map((p) {
            final number = p['number'] ?? '';
            final label = p['label'] ?? '';
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.phone, color: Color(0xFF2ECC71), size: 20),
              title: Text(
                number,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              subtitle: label.isNotEmpty
                  ? Text(label, style: const TextStyle(color: Colors.white38, fontSize: 12))
                  : null,
              onTap: () => Navigator.pop(context, number),
            );
          }),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('İptal', style: TextStyle(color: Colors.white38)),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────
// Kanal seçim dialogu
// ─────────────────────────────────────────────
class _ChannelPickerDialog extends StatefulWidget {
  final String contactName;
  final List<ContactChannel> initialChannels;

  const _ChannelPickerDialog({
    required this.contactName,
    this.initialChannels = const [ContactChannel.notification],
  });

  @override
  State<_ChannelPickerDialog> createState() => _ChannelPickerDialogState();
}

class _ChannelPickerDialogState extends State<_ChannelPickerDialog> {
  late List<ContactChannel> _selected;

  @override
  void initState() {
    super.initState();
    _selected = List.from(widget.initialChannels);
  }

  void _toggle(ContactChannel channel) async {
    // SMS seçilirken izin iste
    if (channel == ContactChannel.sms && !_selected.contains(channel)) {
      final status = await Permission.sms.request();
      if (!status.isGranted) return;
    }
    setState(() {
      if (_selected.contains(channel)) {
        _selected.remove(channel);
      } else {
        _selected.add(channel);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${widget.contactName} — Kanallar'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ChannelCheckTile(
            icon: Icons.notifications,
            label: 'Bildirim',
            sublabel: 'FCM push notification',
            value: _selected.contains(ContactChannel.notification),
            onChanged: (_) => _toggle(ContactChannel.notification),
          ),
          _ChannelCheckTile(
            icon: Icons.chat,
            label: 'WhatsApp',
            sublabel: 'Twilio WhatsApp mesajı',
            value: _selected.contains(ContactChannel.whatsapp),
            onChanged: (_) => _toggle(ContactChannel.whatsapp),
          ),
          _ChannelCheckTile(
            icon: Icons.phone,
            label: 'Telefon Araması',
            sublabel: 'Twilio sesli arama',
            value: _selected.contains(ContactChannel.call),
            onChanged: (_) => _toggle(ContactChannel.call),
          ),
          if (Platform.isAndroid)
            _ChannelCheckTile(
              icon: Icons.sms,
              label: 'SMS',
              sublabel: 'Cihazdan doğrudan SMS (internet gerektirmez)',
              value: _selected.contains(ContactChannel.sms),
              onChanged: (_) => _toggle(ContactChannel.sms),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('İptal'),
        ),
        FilledButton(
          onPressed: _selected.isEmpty ? null : () => Navigator.pop(context, _selected),
          child: const Text('Tamam'),
        ),
      ],
    );
  }
}

class _ChannelCheckTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String sublabel;
  final bool value;
  final ValueChanged<bool?> onChanged;

  const _ChannelCheckTile({
    required this.icon,
    required this.label,
    required this.sublabel,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return CheckboxListTile(
      secondary: Icon(icon),
      title: Text(label),
      subtitle: Text(sublabel, style: const TextStyle(fontSize: 12)),
      value: value,
      onChanged: onChanged,
      contentPadding: EdgeInsets.zero,
    );
  }
}

// ─────────────────────────────────────────────
// Düzenlenebilir kişi kartı
// ─────────────────────────────────────────────
class _ContactEditTile extends StatelessWidget {
  final EmergencyContact contact;
  final VoidCallback onEditChannels;
  final VoidCallback onEditPhone;
  final VoidCallback onDelete;
  final ValueChanged<bool> onToggleEnabled;

  const _ContactEditTile({
    super.key,
    required this.contact,
    required this.onEditChannels,
    required this.onEditPhone,
    required this.onDelete,
    required this.onToggleEnabled,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.07),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Opacity(
        opacity: contact.isEnabled ? 1.0 : 0.45,
        child: Row(
          children: [
            // Aktif/pasif checkbox
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: contact.isEnabled,
                onChanged: (v) => onToggleEnabled(v ?? true),
                activeColor: const Color(0xFFE63946),
                side: const BorderSide(color: Colors.white38),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 4),

            // Sürükleme tutacağı
            const Icon(Icons.drag_handle, color: Colors.white30),
            const SizedBox(width: 8),

            // İsim, telefon ve kanallar
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    contact.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    contact.phone,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  // Kanal chipleri
                  Wrap(
                    spacing: 4,
                    children: [
                      if (contact.hasChannel(ContactChannel.notification))
                        _ChannelChip(label: 'Bildirim', color: Colors.blue),
                      if (contact.hasChannel(ContactChannel.whatsapp))
                        _ChannelChip(label: 'WA', color: const Color(0xFF25D366)),
                      if (contact.hasChannel(ContactChannel.call))
                        _ChannelChip(label: 'Arama', color: Colors.orange),
                      if (contact.hasChannel(ContactChannel.sms))
                        _ChannelChip(label: 'SMS', color: Colors.purple),
                    ],
                  ),
                ],
              ),
            ),

            // Telefon düzenleme butonu
            IconButton(
              icon: const Icon(Icons.phone, color: Colors.white38, size: 20),
              onPressed: onEditPhone,
              tooltip: 'Numarayı düzenle',
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.all(6),
            ),

            // Kanal düzenleme butonu
            IconButton(
              icon: const Icon(Icons.edit, color: Colors.white54, size: 20),
              onPressed: onEditChannels,
              tooltip: 'Kanalları düzenle',
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.all(6),
            ),

            // Sil butonu
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
              onPressed: onDelete,
              tooltip: 'Sil',
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.all(6),
            ),
          ],
        ),
      ),
    );
  }
}

/// Küçük kanal etiketi
class _ChannelChip extends StatelessWidget {
  final String label;
  final Color color;

  const _ChannelChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.2),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 10),
      ),
    );
  }
}

// ─────────────────────────────────────────────
// Yardımcı widget'lar
// ─────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;

  const _SectionHeader({required this.title, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFFE63946), size: 20),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
      ],
    );
  }
}

class _DarkTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final String label;
  final int maxLines;
  final TextInputType keyboardType;

  const _DarkTextField({
    required this.controller,
    required this.hint,
    required this.label,
    this.maxLines = 1,
    this.keyboardType = TextInputType.text,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Colors.white54),
        hintStyle: const TextStyle(color: Colors.white30),
        filled: true,
        fillColor: Colors.white.withOpacity(0.07),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.2)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE63946)),
        ),
      ),
    );
  }
}
