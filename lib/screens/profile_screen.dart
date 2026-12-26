
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../utils/constants.dart';
import '../widgets/driver_avatar.dart';
import '../widgets/ui.dart';

/// ما يملك السائق تغييره عن نفسه: اسمه وهاتفه وصورته.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  // قاعدة الخادم نفسها: رقمٌ يرفضه يُقال هنا قبل الإرسال
  static final _phonePattern = RegExp(r'^[0-9+][0-9\s-]{5,19}$');

  final _form = GlobalKey<FormState>();
  late final AuthUser? _user = context.read<AuthService>().user;
  late final _name = TextEditingController(text: _user?.name);
  late final _phone = TextEditingController(text: _user?.phone);
  Uint8List? _photo;
  bool _removePhoto = false;
  bool _saving = false;

  bool get _hasPhoto => _photo != null || (!_removePhoto && _user?.avatarUrl != null);

  bool get _changed =>
      _photo != null ||
      _removePhoto ||
      _name.text.trim() != _user?.name ||
      _phone.text.trim() != _user?.phone;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _choosePhoto() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('التقط صورة'),
              onTap: () => Navigator.pop(context, 'camera')),
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('اختر من الصور'),
              onTap: () => Navigator.pop(context, 'gallery')),
          if (_hasPhoto)
            ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                title: const Text('احذف الصورة'),
                onTap: () => Navigator.pop(context, 'remove')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'remove') {
      setState(() {
        _photo = null;
        _removePhoto = _user?.avatarUrl != null;
      });
      return;
    }
    try {
      final shot = await ImagePicker().pickImage(
          source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
          preferredCameraDevice: CameraDevice.front,
          maxWidth: 800,
          maxHeight: 800,
          imageQuality: 82);
      final bytes = await shot?.readAsBytes();
      if (bytes == null || !mounted) return;
      setState(() {
        _photo = bytes;
        _removePhoto = false;
      });
    } on PlatformException {
      if (mounted) showNotice(context, 'اسمح بالكاميرا والصور من إعدادات التطبيق', error: true);
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (!_changed) return Navigator.pop(context);
    setState(() => _saving = true);
    final error = await context
        .read<AuthService>()
        .updateProfile(name: _name.text, phone: _phone.text, photo: _photo, removePhoto: _removePhoto);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) return showNotice(context, error, error: true);
    showNotice(context, 'حُفظت بياناتك');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('بياناتي')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 24), children: [
          Center(
            child: Semantics(
              button: true,
              label: 'غيّر صورتك',
              child: GestureDetector(
                onTap: _saving ? null : _choosePhoto,
                child: DriverAvatar(
                    name: _name.text, url: _removePhoto ? null : _user?.avatarUrl, bytes: _photo, radius: 54),
              ),
            ),
          ),
          Center(
            child: TextButton.icon(
              onPressed: _saving ? null : _choosePhoto,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(_hasPhoto ? 'غيّر الصورة' : 'أضف صورة'),
            ),
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _name,
            enabled: !_saving,
            maxLength: 80,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            decoration: const InputDecoration(labelText: 'الاسم', counterText: ''),
            validator: (v) => (v ?? '').trim().length < 2 ? 'اكتب اسمك كما يعرفك المتجر' : null,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _phone,
            enabled: !_saving,
            maxLength: 20,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            autofillHints: const [AutofillHints.telephoneNumber],
            decoration: const InputDecoration(labelText: 'رقم الهاتف', counterText: ''),
            validator: (v) {
              final value = (v ?? '').trim();
              return value.isEmpty || _phonePattern.hasMatch(value) ? null : 'اكتب رقماً صحيحاً مثل 0933111222';
            },
          ),
          const SizedBox(height: 14),
          Text('بريد الدخول ${_user?.email ?? ''} لا يتغيّر من هنا. راجع الإدارة لتغييره.', style: text.bodySmall),
          const SizedBox(height: 22),
          BusyButton(label: 'احفظ', busy: _saving, onPressed: _save),
        ]),
      ),
    );
  }
}
