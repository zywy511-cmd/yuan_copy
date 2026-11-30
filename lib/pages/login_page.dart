import 'package:material_ui/material_ui.dart';

import '../state/auth.dart';
import '../theme/copy_theme.dart';

/// 拷贝漫画登录 / 注册页（只做拷贝入口，一个页面切换两种模式）。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _userCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  bool _register = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _userCtrl.dispose();
    _pwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final username = _userCtrl.text.trim();
    final password = _pwdCtrl.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '帳號和密碼都要填');
      return;
    }
    if (_register && username.length < 6) {
      setState(() => _error = '帳號需 6–36 位');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_register) {
        await Auth.instance.register(username, password);
      } else {
        await Auth.instance.login(username, password);
      }
      if (!mounted) return;
      Navigator.of(context).maybePop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _friendly(e);
      });
    }
  }

  String _friendly(Object e) {
    final text = e.toString();
    if (text.contains('不存在')) return '帳號不存在，或帳號密碼不匹配';
    if (text.contains('密碼') || text.contains('密码')) return '密碼不正確';
    return text.replaceFirst('CopyApiException: ', '');
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(title: Text(_register ? '註冊' : '登錄')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  gradient: CopyStyle.headerGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.auto_stories,
                  color: Colors.white,
                  size: 32,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Center(
              child: Text(
                '拷貝漫畫帳號',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: CopyStyle.titleColor(context),
                ),
              ),
            ),
            const SizedBox(height: 22),
            _field(
              controller: _userCtrl,
              hint: '帳號（6–36 位）',
              icon: Icons.person_outline,
              dark: dark,
            ),
            const SizedBox(height: 12),
            _field(
              controller: _pwdCtrl,
              hint: '密碼',
              icon: Icons.lock_outline,
              dark: dark,
              obscure: true,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: CopyStyle.redTag),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              height: 46,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: CopyStyle.brand,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _register ? '註冊並登錄' : '登錄',
                        style: const TextStyle(fontSize: 15),
                      ),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _register = !_register;
                      _error = null;
                    }),
              child: Text(_register ? '已有帳號，去登錄' : '沒有帳號，去註冊'),
            ),
            const SizedBox(height: 18),
            Text(
              '登錄走官方 App 的 /api/v3/login 接口（帶設備指紋與簽名校驗），'
              '密碼只在本機加密後提交，不保存明文。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                height: 1.6,
                color: CopyStyle.subColor(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    required bool dark,
    bool obscure = false,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      style: TextStyle(fontSize: 14, color: CopyStyle.titleColor(context)),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 13, color: CopyStyle.subColor(context)),
        prefixIcon: Icon(icon, size: 18, color: CopyStyle.subColor(context)),
        filled: true,
        fillColor: CopyStyle.sectionBg(context),
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: CopyStyle.dividerColor(context)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: CopyStyle.dividerColor(context)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: CopyStyle.brand),
        ),
      ),
    );
  }
}
