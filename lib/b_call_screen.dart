import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:rb_voice/rb_voice.dart';

import 'app_fonts.dart';
import 'audio_manager.dart';
import 'dialer_screen.dart';
import 'glass.dart';
import 'globals.dart';
import 'phone_attribution.dart';
import 'pressable.dart';
import 'ui_b_panels.dart';
import 'zego_endpoint_store.dart';
import 'third_party_call.dart';
import 'zego_service.dart';

/// B 端：图11 接听页（常驻等待来电）
class BCallScreen extends StatefulWidget {
  const BCallScreen({super.key});

  @override
  State<BCallScreen> createState() => _BCallScreenState();
}

class _BCallScreenState extends State<BCallScreen> {
  static const Color _chip = Color(0xFF3A3A3C);
  static const Color _chipActive = Color(0xFF46415C);
  static const Color _grey = Color(0xFF8E8E93);
  static const Color _green = Color(0xFF34C759);
  static const Color _red = Color(0xFFFF3B30);

  final ZegoService _zego = ZegoService();

  // idle 等待来电 / ringing 来电中 / in_call 通话中 / mirror 10086/10010 仅展示
  String _status = 'idle';
  String _number = '';
  String _attribution = '';
  String _recordId = '';
  bool _hotline = false;
  int _seconds = 0;
  Timer? _timer;
  Timer? _mirrorTimer;

  // ---- 7.0：B 端模式选择（演示通话 / 真实电话）与 A 端在线灯 ----
  bool _peerOnline = false;
  String _mode = Globals.callMode;
  int _callToken = 0;
  bool _accepting = false;
  bool _finishing = false;
  Map<String, dynamic>? _pendingInvite;
  // v5.0.20：对端因第三方来电把本通置为「保持」（越狱版 A 端才会发这条信令）
  bool _peerHeld = false;

  // ---- ID 控制面板（输入框等控件在 IdControlPanel 内部）----
  String _switchPhase = 'idle';
  String _switchText = '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    Globals.speakerOn = false; // v40：每次进来默认听筒
    // B 端已去掉「免提」「耳返」按钮：免提只在 A 端操作；耳返常关避免外放啸叫。
    Globals.sidetoneEnabled = false;
    _zego.onSignalReceived = _onSignal;
    // 线路切换的进度/结果（服务层推进，界面只负责显示）
    _zego.onSwitchStatus = (String phase, String text) {
      if (!mounted) return;
      setState(() {
        _switchPhase = phase;
        _switchText = text;
      });
    };
    await ZegoEndpointStore.ensureLoaded();
    await _zego.loginRoom('B_User');
    // v5.0.20：B 端自己也可能被运营商来电打断，同样要收尾并告知 A 端
    RbVoice.instance.onCallEvent = _onCallEvent;
    // 7.0：没有变声链路，进页面不再预热模型；这里挂上对端在线指示灯
    _zego.onPeerOnlineChanged = (bool online) {
      if (mounted) setState(() => _peerOnline = online);
    };
    // 降噪参数下发到原生侧（通话开始时还会再下发一次）
    await RbVoice.instance.setDenoise(
      on: Globals.denoiseOn,
      level: Globals.denoiseLevel,
    );
    if (!mounted) return;
    setState(() {});
  }

  void _onSignal(Map<String, dynamic> data) {
    final String type = (data['type'] ?? '').toString();
    if (type == 'invite') {
      // 正在真实通话中不接新来电；呼入/特服展示阶段收到新的 invite 视为对方重新拨打，
      // 直接覆盖旧来电（真实使用中 A 端超时/重拨时常见）。收尾中则排队，收完再响。
      if (_status == 'in_call') return;
      if (_finishing) {
        _pendingInvite = Map<String, dynamic>.from(data);
        RbVoice.instance.logf('来电：上一通收尾中，先挂起新来电 $_number');
        return;
      }
      _applyInvite(data);
    } else if (type == 'hangup' || type == 'reject') {
      if (_status == 'idle') return;
      _pendingInvite = null;
      _finishTalk();
    } else if (type == 'zego_carrier_end') {
      // v5.0.20：A 端遇到运营商来电，本通由 A 端结束
      if (_status == 'idle') return;
      _pendingInvite = null;
      RbVoice.instance.logf('【第三方通话】A 端因来电结束本通：${data['reason'] ?? ''}');
      _showSnack(ThirdPartyCall.peerEndedText((data['reason'] ?? '').toString()));
      _finishTalk();
    } else if (type == 'zego_carrier_hold') {
      // 预留：越狱版 A 端把本通置为「保持」时用（现在 App 版不发这条）
      if (_status == 'idle') return;
      RbVoice.instance.logf('【第三方通话】A 端保持本通：${data['reason'] ?? ''}');
      _peerHeld = true;
      if (mounted) setState(() {});
      _showSnack('对方有来电，通话已保持');
    } else if (type == 'zego_carrier_resume') {
      if (_status == 'idle') return;
      _peerHeld = false;
      if (mounted) setState(() {});
      _showSnack('对方已恢复通话');
    }
  }

  /// B 端侧第三方通话事件：自己手机上来了真实电话，或者音频会话被系统收走。
  /// 现在没有 CallKit，被收走的麦克风拿不回来，只能结束本通并告知 A 端。
  void _onCallEvent(Map<String, dynamic> ev) {
    final String kind = (ev['kind'] ?? '').toString();
    if (!ThirdPartyCall.mustEndOurCall(kind)) return;
    if (_status == 'idle') return;
    RbVoice.instance.logf('【第三方通话】B 端收到 $ev，结束本通（状态=$_status）');
    unawaited(_finishByThirdParty(kind: kind));
  }

  Future<void> _finishByThirdParty({required String kind}) async {
    if (_status == 'idle' || _finishing) return;
    try {
      await _zego.send(<String, dynamic>{
        'type': 'zego_carrier_end',
        'reason': ThirdPartyCall.endReason(kind),
        'kind': kind,
      });
    } catch (_) {
      // 发不出去也要本地收尾
    }
    _showSnack(ThirdPartyCall.isCarrierKind(kind) ? '有来电，通话已结束' : '音频被打断，通话已结束');
    await _finishTalk();
  }

  void _applyInvite(Map<String, dynamic> data) {
    // 如果旧状态还在响铃/特服展示，先清掉旧铃声和旧计时器
    if (_status != 'idle') {
      AudioManager().stop();
      _timer?.cancel();
      _timer = null;
      _mirrorTimer?.cancel();
      _mirrorTimer = null;
      _seconds = 0;
    }
    _callToken++;
    _accepting = false;
    _peerHeld = false;
    _number = (data['number'] ?? '').toString();
    _attribution = (data['attribution'] ?? '').toString();
    _hotline = data['hotline'] == true;
    _status = _hotline ? 'mirror' : 'ringing';
    // 用户可能正停在拨号盘/联系人这些二级页面（B 端首页才是通话页），
    // 来电界面会被盖住，只听到铃声却找不到接听按钮。先把上层路由全部收回。
    if (mounted) {
      final NavigatorState nav = Navigator.of(context);
      if (nav.canPop()) {
        nav.popUntil((Route<dynamic> r) => r.isFirst);
      }
    }
    if (mounted) setState(() {});
    if (_attribution.isEmpty) _resolveAttribution(_number);
    if (_hotline) {
      // 10086 / 10010：B 端只展示 A 端拨打的号码和归属地，不响铃、不需要接听。
      RbVoice.instance.logf('特服展示 $_number · $_attribution（无需接听）');
      _mirrorTimer?.cancel();
      _mirrorTimer = Timer(const Duration(seconds: 90), () {
        if (!mounted || _status != 'mirror') return;
        _finishTalk();
      });
      return;
    }
    RbVoice.instance.logf('来电 $_number · $_attribution');
    // 振铃阶段不再预热麦克风引擎。真机 B 端日志：来电时预热，会话还停在铃声的
    // Playback/44100，引擎就按 44100 建好了；接听时会话切成 48000，引擎被停、
    // 拉起报 -10868，只能重搭——那一下正好把 Zego 的输出单元拆掉，右侧声浪整段 0.0。
    // 现在改成：接听时先停铃声、把会话锁到 48k，再预热（见 _accept）。
    RbVoice.instance.logf('来电：振铃阶段不预热引擎（等接听、会话锁 48k 后再起）');
    _createRecord();
    unawaited(AudioManager().startRing()); // B 端振铃
  }

  /// 兼容旧版 A 端：invite 没带 attribution 时，B 端本地补查一次。
  Future<void> _resolveAttribution(String number) async {
    final String attr = await PhoneAttribution.lookup(number);
    if (!mounted || _status == 'idle' || _number != number) return;
    if (attr.isEmpty || attr == _attribution) return;
    setState(() => _attribution = attr);
  }

  Future<void> _createRecord() async {
    _recordId = await Globals.addCallRecord(_number, direction: 'in');
  }

  void _startTimer() {
    _timer?.cancel();
    _seconds = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) return;
      setState(() => _seconds++);
    });
  }

  Future<void> _openDialer() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext c) => const DialerScreen(),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  bool _acceptStillValid(int token) =>
      mounted &&
      token == _callToken &&
      !_finishing &&
      (_status == 'ringing' || _status == 'in_call');

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 5),
        backgroundColor: const Color(0xFFB3261E),
      ),
    );
  }

  Future<void> _accept() async {
    if (_status == 'idle') {
      _snack('当前没有来电');
      return;
    }
    if (_status != 'ringing') return;
    if (_accepting || _finishing) {
      RbVoice.instance.logf('接听：忽略重复点击（accepting=$_accepting finishing=$_finishing）');
      return;
    }
    final int token = ++_callToken;
    _accepting = true;
    RbVoice.instance.logf('接听：点击接听 号码=$_number 模式=${Globals.callMode}');
    // 先切 UI：原生 iPhone 点接听后立即进入通话计时，不让用户等音频链路
    // 初始化完才有反馈（以前 setState 在几次 await 之后，任何一步异常都会
    // 表现成「点接听没反应」）。
    setState(() => _status = 'in_call');
    _startTimer();
    // v5.0.18：B 端进入通话态就开近距离熄屏（贴脸黑屏、抬手亮屏，同原生电话）
    unawaited(RbVoice.instance.setProximity(on: true));
    try {
      RbVoice.instance.logf('接听：停铃声');
      await AudioManager().stop(); // 先停铃声，再开麦
      if (!_acceptStillValid(token)) return;
      // audioplayers 停铃声会把音频会话一起关掉，App 掉回 SoloAmbient，
      // 对方的声音和耳返就全没了。停完立刻抢回来，稍后再补一次。
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!_acceptStillValid(token)) return;
      // 只在推流前抢一次会话（此时 Zego 还没开始播远端流，不会和它抢）。
      // 之前 900ms 那次落在通话中，会把 Zego 的输出单元拆掉，远端彻底没声。
      await RbVoice.instance.reassertSession();
      if (!_acceptStillValid(token)) return;      if (!_acceptStillValid(token)) return;
      // 放一声 880Hz 自检音：听到=本机输出链路正常，听不到=问题在本机，别再去查对方。
      RbVoice.instance.playProbe();
      RbVoice.instance.logFootprint('接听前');
      if (!_acceptStillValid(token)) return;
      // 确保仍在房间（App 从后台回来/首次登录抖动后，直接 send 会失败）
      try {
        await _zego.loginRoom('B_User');
      } catch (e) {
        RbVoice.instance.logf('接听：补登录房间失败 $e');
      }
      if (!_acceptStillValid(token)) return;
      // accept 信令最多重发 3 次：Zego setRoomExtraInfo 偶发失败时不能让 A 一直振铃
      Object? sendErr;
      for (int attempt = 1; attempt <= 3; attempt++) {
        try {
          await _zego.send(<String, dynamic>{'type': 'accept'});
          sendErr = null;
          break;
        } catch (e) {
          sendErr = e;
          RbVoice.instance.logf('接听：发送 accept 第 $attempt 次失败 $e');
          await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
          if (!_acceptStillValid(token)) return;
        }
      }
      if (sendErr != null) {
        RbVoice.instance.logf('接听：accept 信令发送失败，结束本通 $sendErr');
        _showSnack('接听失败：信令发送失败，请重试');
        await _hangUp();
        return;
      }
      if (!_acceptStillValid(token)) return;
      RbVoice.instance.logf('接听：已发出 accept，开始推流');
      await _zego.startPublish(); // 推自己的麦克风流
      if (!_acceptStillValid(token)) return;
      RbVoice.instance.logf('接听：推流流程结束');
      if (mounted) setState(() {});
      final String recordId = _recordId;
      if (recordId.isNotEmpty) {
        await Globals.updateCallRecord(recordId, answered: true);
      }
    } catch (e) {
      // 任何一步异常都要给用户明确提示，并且恢复到可再次接听的状态，
      // 不能停在静默的 in_call/ringing 卡死。
      RbVoice.instance.logf('接听异常：$e');
      if (!mounted || token != _callToken) return;
      _showSnack('接听失败：$e');
      try {
        await _zego.stopPublish();
      } catch (_) {}
      if (!mounted || token != _callToken) return;
      _timer?.cancel();
      _seconds = 0;
      if (_status != 'idle' && !_finishing) {
        // v5.0.18：接听失败退回响铃态，熄屏也要跟着退（振铃时贴脸不能黑屏）
        unawaited(RbVoice.instance.setProximity(on: false));
        setState(() => _status = 'ringing');
        // 恢复振铃，允许用户再点一次接听
        unawaited(AudioManager().startRing());
      }
    } finally {
      if (token == _callToken) _accepting = false;
    }
  }

  Future<void> _hangUp() async {
    if (_status == 'idle' || _finishing) return;
    _finishing = true;
    _callToken++;
    _accepting = false;
    _peerHeld = false;
    try {
      await _zego.send(<String, dynamic>{'type': 'hangup'});
    } catch (_) {
      // 发送失败也继续本地收尾，避免界面卡在通话中
    }
    await _finishTalk(alreadyFinishing: true);
  }

  Future<void> _finishTalk({bool alreadyFinishing = false}) async {
    if (!alreadyFinishing && (_finishing || _status == 'idle')) return;
    _finishing = true;
    _callToken++;
    _accepting = false;
    _peerHeld = false;
    _timer?.cancel();
    _mirrorTimer?.cancel();
    _mirrorTimer = null;
    final int duration = _seconds;
    final bool answered = _status == 'in_call';
    final String recordId = _recordId;
    try {
      await AudioManager().stop();
      await _zego.stopPublish();
      if (recordId.isNotEmpty) {
        await Globals.updateCallRecord(
          recordId,
          duration: duration,
          answered: answered,
        );
      }
    } catch (_) {
      // 收尾异常不应把界面卡在通话中
    } finally {
      _recordId = '';
      _number = '';
      _attribution = '';
      _hotline = false;
      _seconds = 0;
      _status = 'idle';
      _finishing = false;
      // v5.0.18：挂断必须成对关掉近距离熄屏，否则之后普通页面也会贴脸黑屏
      unawaited(RbVoice.instance.setProximity(on: false));
      if (mounted) setState(() {});
      final Map<String, dynamic>? pending = _pendingInvite;
      _pendingInvite = null;
      if (pending != null) {
        // 收尾期间挂起的新来电，现在立即响铃
        _applyInvite(pending);
      }
    }
  }

  Future<void> _sendCommand(String action) async {
    await _zego.send(<String, dynamic>{'type': 'command', 'action': action});
    if (!mounted) return;
    const Map<String, String> labels = <String, String>{
      'busy': '播放忙音',
      'empty': '播放空号',
      'power_off': '播放关机',
      'in_call': '播放正忙',
      'unreachable': '播放无法接通',
      'mute': '静音',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已发送：${labels[action] ?? action}'),
        duration: const Duration(milliseconds: 800),
      ),
    );
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  @override
  void dispose() {
    unawaited(RbVoice.instance.setProximity(on: false)); // v5.0.18：退出页面兜底还原屏幕
    _timer?.cancel();
    _mirrorTimer?.cancel();
    _zego.stopHeartbeat();
    AudioManager().stop();
    _zego.stopPublish();
    _zego.onSignalReceived = null;
    _zego.onSwitchStatus = null;
    RbVoice.instance.onCallEvent = null;
    _zego.logoutRoom();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: CallBackground(
        child: SafeArea(
          child: _status == 'mirror'
              ? _buildHotlineMirror()
              : _buildResponsiveControlBody(),
        ),
      ),
    );
  }

  /// 10086 / 10010：B 端只显示 A 端拨打的号码与归属地，不响铃、不显示接听键。
  Widget _buildHotlineMirror() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _number,
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: AppFonts.displayFamily,
                  fontSize: 46,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (_attribution.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _attribution,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFB0B0B5),
                  fontSize: 17,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// B 端控制页按 iPhone XR（414×818 安全区）原生尺寸设计；
  /// 小屏（375×667 等 iOS 12 机型）整体等比缩到屏幕内，避免底部接听键被顶出屏幕。
  Widget _buildResponsiveControlBody() {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double dw = 414;
        const double dh = 818;
        final double scale = math.min(
          1.0,
          math.min(c.maxWidth / dw, c.maxHeight / dh),
        );
        return Center(
          child: SizedBox(
            width: dw * scale,
            height: dh * scale,
            child: FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(width: dw, height: dh, child: _buildControlBody()),
            ),
          ),
        );
      },
    );
  }

  Widget _buildControlBody() {
    return Column(
      children: <Widget>[
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Pressable(
                onTap: _openDialer,
                pressedScale: 0.92,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A3A3C),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(CupertinoIcons.chevron_left,
                          color: Color(0xFF0A84FF), size: 16),
                      SizedBox(width: 2),
                      Text(
                        '拨号键盘',
                        style: TextStyle(
                          color: Color(0xFF0A84FF),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              const Text(
                'B 端（控制）',
                style: TextStyle(color: Color(0x8AFFFFFF), fontSize: 14),
              ),
              const Spacer(),
              const SizedBox(width: 82),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _number.isEmpty ? '等待来电' : _number,
              maxLines: 1,
              style: TextStyle(
                color: _number.isEmpty
                    ? const Color(0xFF6E6E73)
                    : Colors.white,
                fontFamily: AppFonts.displayFamily,
                fontSize: 34,
                fontWeight: FontWeight.w300,
                fontFeatures: const <FontFeature>[
                  FontFeature.tabularFigures(),
                ],
              ),
            ),
          ),
        ),
        if (_attribution.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              _attribution,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFB0B0B5),
                fontSize: 15,
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          _status == 'ringing'
              ? '来电中...'
              : (_peerHeld ? '对方有来电 · 通话保持中' : Globals.formatDuration(_seconds)),
          style: TextStyle(
            color: _peerHeld ? const Color(0xFFFF9F0A) : _grey,
            fontSize: 20,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: SingleChildScrollView(
            child: _buildPanel(),
          ),
        ),
        _buildMuteRow(),
        const SizedBox(height: 10),
        _buildCommandRow(),
        const SizedBox(height: 18),
        _buildAnswerRow(),
        const SizedBox(height: 24),
      ],
    );
  }

  // ---------------- 7.0：模式选择 + 对端在线 ----------------

  Widget _buildPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildModePanel(),
        _buildIdPanel(),
      ],
    );
  }

  /// 选模式：演示通话 = 不拨运营商、走自家 Zego；真实电话 = 放行运营商真拨。
  /// 选择结果立刻落盘并广播给 A 端，A 端点拨出键时按它决定走向。
  Future<void> _setMode(String m) async {
    setState(() => _mode = m);
    Globals.callMode = m;
    await Globals.saveCallMode(m);
    try {
      await _zego.loginRoom('B_User');
      await _zego.send(<String, dynamic>{'type': 'mode', 'mode': m});
    } catch (_) {}
    RbVoice.instance.logf('B 端模式 -> $m');
    _snack(m == 'real' ? '已选：真实电话（A 端会真拨）' : '已选：演示通话（走 Zego 语音）');
  }

  Widget _buildModePanel() {
    final bool demo = _mode != 'real';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
        decoration: BoxDecoration(
          // 7.0.1：B 端是深色底，原来的半透明白底太淡，实机几乎看不见第二个按钮，
          // 这里改成实色深灰卡片 + 高对比按钮，一眼就能看出有两个选项。
          color: const Color(0xFF1C1C1E),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Text(
                  '下一通怎么走',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'B 端先选',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.4),
                    fontSize: 11,
                  ),
                ),
                const Spacer(),
                _buildPeerDot(),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: _modeButton(
                    label: '演示通话',
                    sub: '不拨运营商 · 走 Zego',
                    selected: demo,
                    color: const Color(0xFF0A84FF),
                    onTap: () => _setMode('demo'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _modeButton(
                    label: '真实电话',
                    sub: '放行运营商 · 真拨',
                    selected: !demo,
                    color: const Color(0xFF34C759),
                    onTap: () => _setMode('real'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              demo
                  ? '当前：演示通话 —— A 端点拨出键后不真拨，直接进 Zego 语音'
                  : '当前：真实电话 —— A 端点拨出键就是运营商真拨',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withOpacity(0.55),
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeButton({
    required String label,
    required String sub,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.97,
      child: Container(
        height: 68,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? color : const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? Colors.white : const Color(0x4DFFFFFF),
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (selected) ...<Widget>[
                  const Icon(CupertinoIcons.checkmark_alt,
                      color: Colors.white, size: 15),
                  const SizedBox(width: 3),
                ],
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: selected
                    ? Colors.white.withOpacity(0.9)
                    : Colors.white.withOpacity(0.45),
                fontSize: 10.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 对端（A 端）在线指示灯：绿=A 端在房间里并有心跳，红=离线
  Widget _buildPeerDot() {
    final Color dot = _peerOnline ? _green : _red;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: dot,
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[
              BoxShadow(color: dot.withOpacity(0.6), blurRadius: 6),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          _peerOnline ? 'A 端在线' : 'A 端离线',
          style: TextStyle(
            color: dot,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ---------------- ID 控制面板（线路 = AppID + AppSign） ----------------

  Widget _buildIdPanel() {
    final bool onCall = _status == 'in_call' || _status == 'mirror';
    final String busyText = onCall
        ? '通话中不可切换'
        : (_zego.switchBusy ? '切换中…' : '双端在线才可切换');
    return IdControlPanel(
      canSwitch: !onCall && _zego.canSwitchEndpoint,
      busyText: busyText,
      statusPhase: _switchPhase,
      statusText: _switchText,
      onSelect: _switchEndpoint,
      onSave: _saveEndpointFromInput,
    );
  }

  /// 选择线路：必须先跟对端确认，两端同时重建引擎才切得过去
  Future<void> _switchEndpoint(int index) async {
    await ZegoEndpointStore.ensureLoaded();
    if (index < 0 || index >= ZegoEndpointStore.endpoints.length) return;
    if (index == ZegoEndpointStore.current) {
      _snack('这条线路已经在用');
      return;
    }
    if (_status == 'in_call' || _status == 'mirror') {
      _snack('通话中不能切换线路，先挂断');
      return;
    }
    if (!_zego.canSwitchEndpoint) {
      _snack('正在切换中，稍等');
      return;
    }
    final ZegoEndpoint ep = ZegoEndpointStore.endpoints[index];
    if (!ep.isValid) {
      _snack('这条线路缺 AppSign，点开下面折叠行补上再切');
      return;
    }
    setState(() {
      _switchPhase = 'preparing';
      _switchText = '等待对端确认…';
    });
    await _zego.requestSwitch(index);
  }

  /// 保存输入框里的 AppID(+AppSign)，然后立刻尝试切过去
  Future<void> _saveEndpointFromInput(int appId, String appSign) async {
    if (_status == 'in_call' || _status == 'mirror') {
      _snack('通话中不能改线路，先挂断');
      return;
    }
    await ZegoEndpointStore.ensureLoaded();
    String sign = appSign;
    if (sign.isEmpty) {
      final int i = ZegoEndpointStore.endpoints
          .indexWhere((ZegoEndpoint e) => e.appId == appId);
      if (i >= 0) sign = ZegoEndpointStore.endpoints[i].appSign;
    }
    if (sign.isEmpty) {
      _snack('新 AppID 必须同时填 AppSign（点开下面的折叠行）');
      return;
    }
    final int index = await ZegoEndpointStore.upsert('线路', appId, sign);
    if (!mounted) return;
    final String tag =
        (index == ZegoEndpointStore.current) ? '（当前线路）' : '';
    _snack('已保存 AppID $appId$tag');
    await _switchEndpoint(index);
  }

  /// 静音：A 端拨号后、未接听前，点此让 A 端停掉所有声音并进入接通计时。
  Widget _buildMuteRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Center(
        child: Pressable(
          onTap: () => _sendCommand('mute'),
          pressedScale: 0.95,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 11),
            decoration: BoxDecoration(
              color: _chipActive,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(CupertinoIcons.mic_slash, color: Colors.white, size: 14),
                SizedBox(width: 6),
                Text('静音',
                    style: TextStyle(color: Colors.white, fontSize: 13)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommandRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: <Widget>[
          _commandButton('播放忙音', () => _sendCommand('busy')),
          _commandButton('播放关机', () => _sendCommand('power_off')),
          _commandButton('播放正忙', () => _sendCommand('in_call')),
          _commandButton('播放无法接通', () => _sendCommand('unreachable')),
          _commandButton('播放空号', () => _sendCommand('empty')),
        ],
      ),
    );
  }

  Widget _commandButton(String label, VoidCallback onTap) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.95,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        decoration: BoxDecoration(
          color: _chip,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label,
            style: const TextStyle(color: Colors.white, fontSize: 13)),
      ),
    );
  }

  Widget _buildAnswerRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (_status != 'in_call') ...<Widget>[
          _circleButton(
            CupertinoIcons.phone_fill,
            _green,
            _accept,
          ),
          const SizedBox(width: 64),
        ],
        _circleButton(
          CupertinoIcons.phone_down_fill,
          _red,
          _hangUp,
        ),
      ],
    );
  }

  Widget _circleButton(IconData icon, Color color, VoidCallback onTap) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.93,
      child: Container(
        width: 70,
        height: 70,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: 32),
      ),
    );
  }
}