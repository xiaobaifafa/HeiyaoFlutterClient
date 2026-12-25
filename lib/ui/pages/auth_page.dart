import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/api/user_error.dart';
import '../../core/api/panel_client.dart';
import '../../core/config/app_config.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/heiyao_logo.dart';
import '../widgets/press_scale.dart';
import '../widgets/surface_card.dart';
import '../widgets/toast.dart';

enum _AuthMode { login, register, forgot }

class AuthPage extends StatefulWidget {
  const AuthPage({super.key, required this.session});

  final SessionController session;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _loginPassword = TextEditingController();
  final _registerPassword = TextEditingController();
  final _registerConfirm = TextEditingController();
  final _forgotPassword = TextEditingController();
  final _forgotConfirm = TextEditingController();
  final _invite = TextEditingController();
  final _emailCode = TextEditingController();
  _AuthMode _mode = _AuthMode.login;
  PanelSiteConfig _site = const PanelSiteConfig();
  bool _siteConfigLoaded = false;
  bool _loadingSiteConfig = false;
  bool _remember = true;
  bool _hidePassword = true;
  bool _submitting = false;
  bool _sliderVerified = false;
  int _sliderResetGeneration = 0;
  bool _turnstileRequested = false;
  final GlobalKey<_TurnstileChallengeState> _turnstileKey =
      GlobalKey<_TurnstileChallengeState>();
  String _turnstileToken = '';
  int _loginFailures = 0;
  int _cooldownSeconds = 0;
  int _countdown = 0;
  Timer? _countdownTimer;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreRememberedFields());
    final startupError = widget.session.errorMessage;
    if (startupError != null && startupError.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showMessage(startupError, isError: true);
      });
    }
  }

  Future<void> _restoreRememberedFields() async {
    final email = await PanelClient.rememberedEmail();
    if (!mounted) return;
    if (email != null && email.isNotEmpty) _email.text = email;
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _cooldownTimer?.cancel();
    _email.dispose();
    _loginPassword.dispose();
    _registerPassword.dispose();
    _registerConfirm.dispose();
    _forgotPassword.dispose();
    _forgotConfirm.dispose();
    _invite.dispose();
    _emailCode.dispose();
    super.dispose();
  }

  Future<void> _loadSiteConfig() async {
    if (_loadingSiteConfig || _siteConfigLoaded) return;
    setState(() => _loadingSiteConfig = true);
    try {
      final config = await widget.session.loadSiteConfig();
      if (mounted) {
        setState(() {
          _site = config;
          _siteConfigLoaded = true;
          _turnstileRequested =
              _turnstileRequested ||
              (_mode == _AuthMode.register && config.isRecaptcha);
        });
      }
    } catch (_) {
      if (mounted) _showMessage('暂时无法读取注册要求，请稍后重试。', isError: true);
    } finally {
      if (mounted) setState(() => _loadingSiteConfig = false);
    }
  }

  Future<void> _sendCode({required bool forReset}) async {
    final email = _email.text.trim();
    if (!_validEmail(email)) {
      _showMessage('请先输入有效邮箱。', isError: true);
      return;
    }
    if (_countdown > 0) return;
    if (_mode == _AuthMode.register &&
        _site.isRecaptcha &&
        _turnstileToken.isEmpty) {
      _showMessage('请先完成 Cloudflare 安全验证。', isError: true);
      return;
    }
    try {
      await PanelClient().sendEmailVerify(
        email,
        forPasswordReset: forReset,
        recaptchaData: _mode == _AuthMode.register ? _turnstileToken : '',
      );
      if (!mounted) return;
      _countdownTimer?.cancel();
      setState(() => _countdown = 60);
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _countdown <= 1) {
          timer.cancel();
          if (mounted) setState(() => _countdown = 0);
        } else {
          setState(() => _countdown--);
        }
      });
      if (_mode == _AuthMode.register && _site.isRecaptcha) {
        _resetTurnstile();
        _showMessage('验证码已发送，请再次完成安全验证后注册。');
      } else {
        _showMessage('验证码已发送，请检查邮箱');
      }
    } catch (error) {
      _showMessage('验证码发送失败：${_message(error)}', isError: true);
    }
  }

  Future<void> _submit() async {
    if (_submitting || widget.session.connecting) return;
    if (_mode == _AuthMode.login && _cooldownSeconds > 0) return;
    if (_mode == _AuthMode.register && !_siteConfigLoaded) {
      _showMessage(
        _loadingSiteConfig ? '正在读取注册要求，请稍候。' : '暂时无法读取注册要求，请稍后重试。',
        isError: true,
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_mode == _AuthMode.login && !_sliderVerified) {
      _showMessage('请先完成安全验证。', isError: true);
      return;
    }
    if (_mode == _AuthMode.register &&
        _site.isRecaptcha &&
        _turnstileToken.isEmpty) {
      _showMessage('请先完成 Cloudflare 安全验证。', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      if (_mode == _AuthMode.login) {
        await widget.session.login(
          email: _email.text,
          password: _loginPassword.text,
          rememberAccount: _remember,
        );
        _loginFailures = 0;
      } else if (_mode == _AuthMode.register) {
        await widget.session.register(
          email: _email.text,
          password: _registerPassword.text,
          inviteCode: _invite.text,
          emailCode: _emailCode.text,
          turnstileToken: _turnstileToken,
          recaptchaData: _site.usesTurnstile ? '' : _turnstileToken,
          useTurnstile: _site.usesTurnstile,
          rememberAccount: _remember,
        );
      } else {
        await PanelClient().forgetPassword(
          email: _email.text,
          emailCode: _emailCode.text,
          newPassword: _forgotPassword.text,
        );
        if (!mounted) return;
        _clearTemporaryInputs();
        setState(() {
          _mode = _AuthMode.login;
          _sliderVerified = false;
          _sliderResetGeneration++;
          _countdown = 0;
        });
        _showMessage('密码已重置，请使用新密码登录');
      }
    } catch (error) {
      final friendly = _message(error);
      if (_mode == _AuthMode.login) {
        _loginFailures++;
        _resetSlider();
        if (_loginFailures >= 3) {
          _loginFailures = 0;
          _startLoginCooldown();
          _showMessage('$friendly · 连续失败，请等待 30 秒后重试。', isError: true);
        } else {
          _showMessage(friendly, isError: true);
        }
      } else {
        if (_mode == _AuthMode.register) _resetTurnstile();
        _showMessage(friendly, isError: true);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _startLoginCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = 30);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldownSeconds <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  void _resetSlider() {
    if (!mounted) return;
    setState(() {
      _sliderVerified = false;
      _sliderResetGeneration++;
    });
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (!_validEmail(email)) return '请输入有效邮箱地址';
    if (_mode == _AuthMode.register && _site.emailWhitelistSuffix.isNotEmpty) {
      final domain = email.split('@').last.toLowerCase();
      final allowed = _site.emailWhitelistSuffix.any((suffix) {
        final normalized = suffix
            .trim()
            .replaceFirst(RegExp(r'^[.@]+'), '')
            .toLowerCase();
        return domain == normalized || domain.endsWith('.$normalized');
      });
      if (!allowed) return '该邮箱后缀暂不支持注册';
    }
    return null;
  }

  bool _validEmail(String value) =>
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value.trim());

  String? _validatePassword(String? value) {
    if ((value ?? '').length < 8) return '密码至少需要 8 位';
    return null;
  }

  String? _validateConfirmation(String? value) {
    final password = _mode == _AuthMode.register
        ? _registerPassword.text
        : _forgotPassword.text;
    return value == password ? null : '两次输入的新密码不一致';
  }

  TextEditingController get _activePassword => switch (_mode) {
    _AuthMode.login => _loginPassword,
    _AuthMode.register => _registerPassword,
    _AuthMode.forgot => _forgotPassword,
  };

  String get _subtitle =>
      _mode == _AuthMode.forgot ? '通过注册邮箱验证身份并设置新密码' : '登录黑曜加速器，连接安全、稳定的专属线路。';

  void _clearTemporaryInputs() {
    _loginPassword.clear();
    _registerPassword.clear();
    _registerConfirm.clear();
    _forgotPassword.clear();
    _forgotConfirm.clear();
    _invite.clear();
    _emailCode.clear();
    _countdownTimer?.cancel();
  }

  String _message(Object error) => userFacingError(error);

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    showHeiyaoToast(context, message, isError: isError);
  }

  String get _title => switch (_mode) {
    _AuthMode.login => '欢迎回来',
    _AuthMode.register => '创建黑曜账号',
    _AuthMode.forgot => '重置登录密码',
  };

  String get _actionLabel => switch (_mode) {
    _AuthMode.login => '登录',
    _AuthMode.register => '创建账号并登录',
    _AuthMode.forgot => '重置密码',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: HeiyaoColors.background,
    body: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 700;
        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _brandHeader(),
                  SizedBox(height: compact ? 9 : 13),
                  SurfaceCard(
                    padding: EdgeInsets.fromLTRB(
                      21,
                      compact ? 14 : 18,
                      21,
                      compact ? 14 : 17,
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, .04),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: Text(
                              _title,
                              key: ValueKey<_AuthMode>(_mode),
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontSize: 19),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _subtitle,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (_mode != _AuthMode.forgot) ...[
                            const SizedBox(height: 9),
                            _modeTabs(),
                          ],
                          const SizedBox(height: 9),
                          TextFormField(
                            controller: _email,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            decoration: _compactDecoration(
                              label: '邮箱',
                              hint: 'name@example.com',
                              icon: Icons.alternate_email_rounded,
                            ),
                            validator: _validateEmail,
                          ),
                          const SizedBox(height: 8),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            child: Column(
                              key: ValueKey<_AuthMode>(_mode),
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _passwordField(),
                                if (_mode == _AuthMode.register ||
                                    _mode == _AuthMode.forgot) ...[
                                  const SizedBox(height: 8),
                                  _confirmationField(),
                                ],
                                if (_mode == _AuthMode.register) ...[
                                  const SizedBox(height: 8),
                                  _inviteField(required: _site.isInviteForce),
                                ],
                                if ((_mode == _AuthMode.register &&
                                        _site.isEmailVerify) ||
                                    _mode == _AuthMode.forgot) ...[
                                  const SizedBox(height: 8),
                                  _emailCodeField(),
                                ],
                                if (_mode == _AuthMode.login)
                                  SizedBox(
                                    height: 32,
                                    child: Row(
                                      children: [
                                        Checkbox.adaptive(
                                          value: _remember,
                                          visualDensity: VisualDensity.compact,
                                          onChanged: (value) => setState(
                                            () => _remember = value ?? false,
                                          ),
                                          activeColor: HeiyaoColors.primary,
                                        ),
                                        const Text(
                                          '记住账号',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: HeiyaoColors.muted,
                                          ),
                                        ),
                                        const Spacer(),
                                        PressScale(
                                          enabled: !_submitting,
                                          child: TextButton(
                                            style: TextButton.styleFrom(
                                              minimumSize: const Size(0, 30),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 5,
                                                  ),
                                            ),
                                            onPressed: _submitting
                                                ? null
                                                : () => _setMode(
                                                    _AuthMode.forgot,
                                                  ),
                                            child: const Text('忘记密码？'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_mode == _AuthMode.register &&
                              _loadingSiteConfig) ...[
                            const SizedBox(height: 5),
                            const LinearProgressIndicator(minHeight: 2),
                          ],
                          if (_mode == _AuthMode.login) ...[
                            const SizedBox(height: 9),
                            _HumanVerificationBar(
                              key: ValueKey<int>(_sliderResetGeneration),
                              verified: _sliderVerified,
                              onCompleted: () => setState(() {
                                _sliderVerified = true;
                              }),
                              onReset: () =>
                                  setState(() => _sliderVerified = false),
                            ),
                            if (_cooldownSeconds > 0) ...[
                              const SizedBox(height: 4),
                              Text(
                                '登录冷却中，请等待 ${_cooldownSeconds}s',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: HeiyaoColors.danger,
                                  fontSize: 10,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ],
                          if (_turnstileRequested && _site.isRecaptcha) ...[
                            if (_mode == _AuthMode.register)
                              const SizedBox(height: 9),
                            _turnstileWidget(),
                          ],
                          const SizedBox(height: 9),
                          _submitButton(),
                          if (_mode == _AuthMode.forgot) ...[
                            const SizedBox(height: 3),
                            PressScale(
                              enabled: !_submitting,
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 30),
                                ),
                                onPressed: _submitting
                                    ? null
                                    : () => _setMode(_AuthMode.login),
                                child: const Text('返回登录'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_site.tosUrl.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Text(
                      '继续即表示你同意站点服务条款：${_site.tosUrl}',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(fontSize: 9),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _brandHeader() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const HeiyaoLogo(size: 42),
      const SizedBox(width: 11),
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '黑曜加速器',
            style: TextStyle(
              fontSize: 17,
              height: 1.15,
              fontWeight: FontWeight.w800,
              color: HeiyaoColors.text,
            ),
          ),
          SizedBox(height: 2),
          Text(
            'HEIYAO NETWORK',
            style: TextStyle(
              fontSize: 8,
              letterSpacing: 1.5,
              color: HeiyaoColors.muted,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ],
  );

  Widget _modeTabs() => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: HeiyaoColors.background,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [_tab('登录', _AuthMode.login), _tab('注册', _AuthMode.register)],
    ),
  );

  Widget _tab(String label, _AuthMode mode) => Expanded(
    child: PressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: _submitting ? null : () => _setMode(mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: _mode == mode ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: _mode == mode
                ? [
                    const BoxShadow(
                      color: Color(0x10000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ]
                : const [],
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: _mode == mode ? HeiyaoColors.primary : HeiyaoColors.muted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    ),
  );

  void _setMode(_AuthMode mode) {
    if (_submitting || _mode == mode) return;
    _clearTemporaryInputs();
    setState(() {
      _mode = mode;
      _sliderVerified = false;
      _sliderResetGeneration++;
      _turnstileToken = '';
      _turnstileRequested =
          _turnstileRequested ||
          (mode == _AuthMode.register &&
              _siteConfigLoaded &&
              _site.isRecaptcha);
      _countdown = 0;
      _hidePassword = true;
    });
    _turnstileKey.currentState?.resetChallenge();
    if (mode == _AuthMode.register && !_siteConfigLoaded) {
      unawaited(_loadSiteConfig());
    }
  }

  void _resetTurnstile() {
    if (!mounted) return;
    setState(() => _turnstileToken = '');
    _turnstileKey.currentState?.resetChallenge();
  }

  Widget _turnstileWidget() {
    return Offstage(
      offstage: _mode != _AuthMode.register,
      child: SizedBox(
        width: double.infinity,
        height: 80,
        child: _TurnstileChallenge(
          key: _turnstileKey,
          siteKey: _site.recaptchaSiteKey,
          onToken: (token) {
            if (mounted) setState(() => _turnstileToken = token);
          },
          onExpired: _resetTurnstile,
        ),
      ),
    );
  }

  Widget _passwordField() => TextFormField(
    controller: _activePassword,
    obscureText: _hidePassword,
    textInputAction: TextInputAction.next,
    decoration: _compactDecoration(
      label: _mode == _AuthMode.forgot ? '新密码' : '密码',
      icon: Icons.lock_outline_rounded,
      suffix: PressScale(
        child: IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _hidePassword = !_hidePassword),
          icon: Icon(
            _hidePassword
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
        ),
      ),
    ),
    validator: _validatePassword,
  );

  Widget _confirmationField() => TextFormField(
    controller: _mode == _AuthMode.register ? _registerConfirm : _forgotConfirm,
    obscureText: _hidePassword,
    textInputAction: TextInputAction.next,
    decoration: _compactDecoration(
      label: _mode == _AuthMode.register ? '确认密码' : '确认新密码',
      icon: Icons.lock_outline_rounded,
    ),
    validator: _validateConfirmation,
  );

  Widget _inviteField({required bool required}) => TextFormField(
    controller: _invite,
    textInputAction: TextInputAction.next,
    decoration: _compactDecoration(
      label: required ? '邀请码（必填）' : '邀请码（选填）',
      icon: Icons.confirmation_number_outlined,
    ),
    validator: (value) =>
        required && (value ?? '').trim().isEmpty ? '请输入邀请码' : null,
  );

  Widget _emailCodeField() => TextFormField(
    controller: _emailCode,
    keyboardType: TextInputType.number,
    textInputAction: TextInputAction.next,
    decoration: _compactDecoration(
      label: '邮箱验证码',
      icon: Icons.verified_user_outlined,
      suffix: PressScale(
        enabled: _countdown == 0 && !widget.session.connecting && !_submitting,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(88, 36),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: _countdown > 0 || widget.session.connecting || _submitting
              ? null
              : () => _sendCode(forReset: _mode == _AuthMode.forgot),
          child: Text(_countdown > 0 ? '${_countdown}s 后重发' : '发送验证码'),
        ),
      ),
    ),
    validator: (value) => (value ?? '').trim().isEmpty ? '请输入邮箱验证码' : null,
  );

  InputDecoration _compactDecoration({
    required String label,
    required IconData icon,
    String? hint,
    Widget? suffix,
  }) => InputDecoration(
    isDense: true,
    constraints: const BoxConstraints(minHeight: 44),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    errorMaxLines: 1,
    errorStyle: const TextStyle(fontSize: 9, height: 1),
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(icon, size: 19),
    prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
    suffixIcon: suffix,
    suffixIconConstraints: const BoxConstraints(minHeight: 40),
  );

  Widget _submitButton() {
    final busy = _submitting || widget.session.connecting;
    final coolingDown = _mode == _AuthMode.login && _cooldownSeconds > 0;
    return PressScale(
      enabled: !busy && !coolingDown,
      child: SizedBox(
        height: 44,
        child: FilledButton(
          onPressed: busy || coolingDown ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: HeiyaoColors.primary,
            foregroundColor: Colors.white,
            disabledBackgroundColor: HeiyaoColors.primary.withValues(alpha: .5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
            ),
          ),
          child: busy
              ? const SizedBox.square(
                  dimension: 19,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  coolingDown ? '请等待 ${_cooldownSeconds}s' : _actionLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
        ),
      ),
    );
  }
}

class _HumanVerificationBar extends StatefulWidget {
  const _HumanVerificationBar({
    super.key,
    required this.verified,
    required this.onCompleted,
    required this.onReset,
  });

  final bool verified;
  final VoidCallback onCompleted;
  final VoidCallback onReset;

  @override
  State<_HumanVerificationBar> createState() => _HumanVerificationBarState();
}

class _HumanVerificationBarState extends State<_HumanVerificationBar> {
  static const double _thumbWidth = 42;

  bool _dragging = false;
  bool _completionReached = false;
  double _left = 0;

  void _updateFromPosition(Offset localPosition, double maxDrag) {
    if (widget.verified || _completionReached || maxDrag <= 0) return;
    final left = (localPosition.dx - _thumbWidth / 2)
        .clamp(0.0, maxDrag)
        .toDouble();
    setState(() => _left = left);
    if (left >= maxDrag * .92) {
      _completionReached = true;
      widget.onCompleted();
      setState(() {
        _left = maxDrag;
        _dragging = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final trackWidth = constraints.maxWidth;
      final maxDrag = (trackWidth - _thumbWidth)
          .clamp(0.0, double.infinity)
          .toDouble();
      final left = _left.clamp(0.0, maxDrag).toDouble();
      return Semantics(
        label: '滑动完成安全验证',
        value: widget.verified ? '验证成功' : '未完成',
        child: MouseRegion(
          cursor: widget.verified
              ? SystemMouseCursors.basic
              : SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: widget.verified
                ? null
                : (_) {
                    _completionReached = false;
                    setState(() => _dragging = true);
                  },
            onHorizontalDragUpdate: widget.verified
                ? null
                : (details) =>
                      _updateFromPosition(details.localPosition, maxDrag),
            onHorizontalDragEnd: widget.verified
                ? null
                : (_) {
                    final completed = _completionReached;
                    setState(() {
                      _dragging = false;
                      _left = completed ? maxDrag : 0;
                    });
                    if (completed) {
                      if (!widget.verified) widget.onCompleted();
                    } else {
                      _completionReached = false;
                      widget.onReset();
                    }
                  },
            onHorizontalDragCancel: widget.verified
                ? null
                : () {
                    final completed = _completionReached;
                    setState(() {
                      _dragging = false;
                      _left = completed ? maxDrag : 0;
                    });
                    if (!completed) {
                      _completionReached = false;
                      widget.onReset();
                    }
                  },
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFFF0F3F8),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HeiyaoColors.border),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: left + _thumbWidth,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      decoration: BoxDecoration(
                        color: HeiyaoColors.success.withValues(
                          alpha: widget.verified ? .18 : .1,
                        ),
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 48),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      child: Text(
                        widget.verified ? '验证通过' : '向右滑动完成安全验证',
                        key: ValueKey<bool>(widget.verified),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.verified
                              ? HeiyaoColors.success
                              : HeiyaoColors.muted,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  AnimatedPositioned(
                    duration: _dragging
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    left: left,
                    top: 2,
                    bottom: 2,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: _thumbWidth,
                      decoration: BoxDecoration(
                        color: widget.verified
                            ? HeiyaoColors.success
                            : Colors.white,
                        borderRadius: BorderRadius.circular(11),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF182A49)
                                .withValues(alpha: .12),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 150),
                        child: Icon(
                          widget.verified
                              ? Icons.check_rounded
                              : Icons.chevron_right_rounded,
                          key: ValueKey<bool>(widget.verified),
                          color: widget.verified
                              ? Colors.white
                              : HeiyaoColors.primary,
                          size: 21,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _TurnstileChallenge extends StatefulWidget {
  const _TurnstileChallenge({
    super.key,
    required this.siteKey,
    required this.onToken,
    required this.onExpired,
  });

  final String siteKey;
  final ValueChanged<String> onToken;
  final VoidCallback onExpired;

  @override
  State<_TurnstileChallenge> createState() => _TurnstileChallengeState();
}

class _TurnstileChallengeState extends State<_TurnstileChallenge> {
  WebviewController? _controller;
  StreamSubscription<WebErrorStatus>? _errorSubscription;
  StreamSubscription<dynamic>? _messageSubscription;
  Timer? _readyTimeout;
  bool _initializing = false;
  bool _initialized = false;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    if (_initializing) return;
    _initializing = true;
    _readyTimeout?.cancel();
    try {
      if (widget.siteKey.trim().isEmpty) {
        if (mounted) setState(() => _error = '站点未提供 Cloudflare 验证密钥。');
        return;
      }
      if (!Platform.isWindows) {
        if (mounted) setState(() => _error = '当前平台暂不支持注册安全验证。');
        return;
      }
      if (mounted) {
        setState(() {
          _error = null;
          _ready = false;
          _initialized = false;
        });
      }
      final runtime = await WebviewController.getWebViewVersion();
      if (!mounted) return;
      if (runtime == null) {
        setState(() => _error = '未检测到 WebView2 Runtime，无法加载 Cloudflare 验证。');
        return;
      }
      final controller = WebviewController();
      _controller = controller;
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _messageSubscription = controller.webMessage.listen(_handleMessage);
      _errorSubscription = controller.onLoadError.listen((status) {
        debugPrint('[Heiyao] Turnstile WebView onLoadError: $status');
        _readyTimeout?.cancel();
        widget.onExpired();
        if (mounted) {
          setState(() => _error = 'Cloudflare 静态验证页加载失败，请检查网络后重试。');
        }
      });
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      if (!mounted) return;
      setState(() => _initialized = true);
      final url = AppConfig.turnstileUrl(widget.siteKey);
      debugPrint('[Heiyao] Turnstile WebView URL: $url');
      _readyTimeout = Timer(const Duration(seconds: 10), () {
        if (!mounted || _ready || _error != null) return;
        setState(() => _error = 'Cloudflare 验证页 10 秒内未就绪，请重新加载。');
      });
      await controller.loadUrl(url);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Cloudflare 验证组件启动失败，请检查 WebView2 Runtime。');
      }
      await _releaseController();
    } finally {
      _initializing = false;
    }
  }

  void _handleMessage(dynamic message) {
    Map<dynamic, dynamic>? payload;
    String? plainMessage;
    dynamic decoded = message;
    for (var depth = 0; depth < 2 && decoded is String; depth++) {
      try {
        decoded = jsonDecode(decoded);
      } on FormatException {
        break;
      }
    }
    if (decoded is Map) {
      payload = decoded;
    } else if (decoded is String) {
      plainMessage = decoded;
    } else {
      return;
    }

    final type = '${payload?['type'] ?? ''}';
    if (type == 'ready') {
      _readyTimeout?.cancel();
      if (mounted) {
        setState(() {
          _ready = true;
          _error = null;
        });
      }
      return;
    }
    if (type == 'token') {
      final token = '${payload?['token'] ?? ''}'.trim();
      if (token.isNotEmpty) {
        debugPrint('[Heiyao] Turnstile token received (${token.length} chars)');
        widget.onToken(token);
        if (mounted) {
          setState(() {
            _ready = true;
            _error = null;
          });
        }
      }
      return;
    }
    if (type == 'expired') {
      widget.onExpired();
      return;
    }
    if (type == 'error') {
      _readyTimeout?.cancel();
      widget.onExpired();
      final detail = '${payload?['message'] ?? ''}'.trim();
      if (mounted) {
        setState(
          () => _error = detail.isEmpty
              ? 'Cloudflare 验证未能启动，请重新加载。sitekey=$_siteKeyHint'
              : 'Cloudflare 验证错误：$detail · sitekey=$_siteKeyHint',
        );
      }
      return;
    }
    final token = plainMessage?.trim() ?? '';
    if (token.toLowerCase().contains('cf error') ||
        token.contains('400020') ||
        token.toLowerCase() == 'error') {
      widget.onExpired();
      if (mounted) {
        setState(
          () => _error = 'Cloudflare 验证错误：$token · sitekey=$_siteKeyHint',
        );
      }
      return;
    }
    if (token.toLowerCase() == 'ready') {
      _readyTimeout?.cancel();
      if (mounted) {
        setState(() {
          _ready = true;
          _error = null;
        });
      }
      return;
    }
    if (token.toLowerCase() == 'expired') {
      widget.onExpired();
      return;
    }
    if (token.isNotEmpty) {
      debugPrint('[Heiyao] Turnstile token received (${token.length} chars)');
      widget.onToken(token);
      if (mounted) {
        setState(() {
          _ready = true;
          _error = null;
        });
      }
    }
  }

  String get _siteKeyHint {
    final siteKey = widget.siteKey.trim();
    final prefix = siteKey.length > 8
        ? '${siteKey.substring(0, 8)}...'
        : siteKey;
    return '$prefix (len=${siteKey.length})';
  }

  void resetChallenge() {
    final controller = _controller;
    if (controller == null) return;
    unawaited(_resetInPage(controller));
  }

  Future<void> _resetInPage(WebviewController controller) async {
    try {
      await controller.executeScript(
        'window.resetTurnstile && window.resetTurnstile()',
      );
    } catch (_) {
      // The static page may still be loading; its readiness timeout provides
      // the recovery path if the reset function is not available yet.
    }
  }

  Future<void> _reload() async {
    if (_initializing) return;
    widget.onExpired();
    await _releaseController();
    if (!mounted) return;
    setState(() {
      _error = null;
      _ready = false;
      _initialized = false;
    });
    unawaited(_initialize());
  }

  @override
  void dispose() {
    unawaited(_releaseController());
    super.dispose();
  }

  Future<void> _releaseController() async {
    _readyTimeout?.cancel();
    _readyTimeout = null;
    final messageSubscription = _messageSubscription;
    _messageSubscription = null;
    final errorSubscription = _errorSubscription;
    _errorSubscription = null;
    final controller = _controller;
    _controller = null;
    final disposal = controller?.dispose();
    await messageSubscription?.cancel();
    await errorSubscription?.cancel();
    if (disposal != null) await disposal;
  }

  @override
  Widget build(BuildContext context) => Container(
    height: 80,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: HeiyaoColors.background,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: HeiyaoColors.border),
    ),
    child: _error != null
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                const Icon(
                  Icons.error_outline,
                  color: HeiyaoColors.danger,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: HeiyaoColors.danger,
                      fontSize: 10,
                    ),
                  ),
                ),
                TextButton(onPressed: _reload, child: const Text('重新加载')),
              ],
            ),
          )
        : _initialized && _controller != null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: RepaintBoundary(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Webview(_controller!),
                  if (!_ready)
                    const ColoredBox(
                      color: HeiyaoColors.background,
                      child: Center(
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: HeiyaoColors.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          )
        : const SizedBox.square(
            dimension: 19,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: HeiyaoColors.primary,
            ),
          ),
  );
}
