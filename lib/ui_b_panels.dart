import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_fonts.dart';
import 'pressable.dart';
import 'zego_endpoint_store.dart';

/// B 端 UI 块：7.0 只保留 ID 控制面板（线路 = AppID + AppSign）。

/// ID 控制面板：下拉选线路 + 右侧输入 AppID 与保存 + AppSign 折叠行 + 状态行
///
/// 线路 = AppID + AppSign 成对出现，只换 AppID 一定被拒，所以 AppSign 是必填项，
/// 但平时折叠起来（64 位十六进制，放显眼位置只会让人不敢点）。
class IdControlPanel extends StatefulWidget {
  const IdControlPanel({
    super.key,
    required this.onSelect,
    required this.onSave,
    this.canSwitch = true,
    this.busyText = '双端在线才可切换',
    this.statusPhase = 'idle',
    this.statusText = '',
    this.showSaveHint = true,
  });

  final ValueChanged<int> onSelect;
  final void Function(int appId, String appSign) onSave;
  final bool canSwitch;
  final String busyText;
  final String statusPhase;
  final String statusText;

  /// 旧版本只做界面（不落盘、不下发）时把这个关掉，按钮就是灰的
  final bool showSaveHint;

  @override
  State<IdControlPanel> createState() => _IdControlPanelState();
}

class _IdControlPanelState extends State<IdControlPanel> {
  static const Color _chip = Color(0xFF3A3A3C);

  final TextEditingController _idCtrl = TextEditingController();
  final TextEditingController _signCtrl = TextEditingController();
  bool _signOpen = false;

  @override
  void dispose() {
    _idCtrl.dispose();
    _signCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final int? appId = int.tryParse(_idCtrl.text.trim());
    final String sign = _signCtrl.text.trim();
    if (appId == null || appId <= 0) {
      _signOpen = true;
      setState(() {});
      return;
    }
    widget.onSave(appId, sign);
    setState(() {
      _idCtrl.clear();
      _signCtrl.clear();
      _signOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<ZegoEndpoint> eps = ZegoEndpointStore.endpoints;
    final int idx = ZegoEndpointStore.current.clamp(0, eps.length - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x14FFFFFF)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('ID 控制',
                      style: TextStyle(color: Colors.white, fontSize: 15)),
                  const Spacer(),
                  Text(
                    widget.busyText,
                    style:
                        const TextStyle(color: Color(0x66FFFFFF), fontSize: 11),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: _chip,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          value: idx,
                          isDense: true,
                          isExpanded: true,
                          borderRadius: BorderRadius.circular(10),
                          dropdownColor: const Color(0xFF2C2C2E),
                          icon: const Icon(CupertinoIcons.chevron_down,
                              color: Color(0xFF0A84FF), size: 14),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontFamily: AppFonts.family,
                            fontFamilyFallback: AppFonts.fallback,
                          ),
                          items: eps
                              .asMap()
                              .entries
                              .map((MapEntry<int, ZegoEndpoint> e) =>
                                  DropdownMenuItem<int>(
                                    value: e.key,
                                    child: Text(
                                      e.value.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ))
                              .toList(),
                          onChanged: widget.canSwitch
                              ? (int? v) {
                                  if (v != null) widget.onSelect(v);
                                }
                              : null,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 76,
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: _chip,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: TextField(
                        controller: _idCtrl,
                        keyboardType: TextInputType.number,
                        enabled: widget.canSwitch,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontFamily: AppFonts.family,
                          fontFamilyFallback: AppFonts.fallback,
                        ),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: 'AppID',
                          hintStyle: TextStyle(
                            color: Color(0x66FFFFFF),
                            fontSize: 12,
                            fontFamily: AppFonts.family,
                            fontFamilyFallback: AppFonts.fallback,
                          ),
                          contentPadding: EdgeInsets.symmetric(vertical: 11),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Pressable(
                    onTap: widget.canSwitch ? _submit : null,
                    pressedScale: 0.93,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3A3A3C),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(CupertinoIcons.arrow_down_to_line,
                              color: widget.canSwitch
                                  ? const Color(0xFF0A84FF)
                                  : const Color(0x66FFFFFF),
                              size: 15),
                          const SizedBox(width: 5),
                          Text('保存',
                              style: TextStyle(
                                color: widget.canSwitch
                                    ? Colors.white
                                    : const Color(0x66FFFFFF),
                                fontSize: 13,
                              )),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() {
                    _signOpen = !_signOpen;
                  });
                },
                child: Row(
                  children: <Widget>[
                    Icon(
                      _signOpen
                          ? CupertinoIcons.chevron_up
                          : CupertinoIcons.chevron_down,
                      color: const Color(0x66FFFFFF),
                      size: 11,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _signOpen
                          ? '收起 AppSign'
                          : (widget.showSaveHint
                              ? 'AppSign（换新 AppID 时必填）'
                              : 'AppSign'),
                      style: const TextStyle(
                          color: Color(0x80FFFFFF), fontSize: 11),
                    ),
                  ],
                ),
              ),
              if (_signOpen) ...<Widget>[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: _chip,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: TextField(
                    controller: _signCtrl,
                    enabled: widget.canSwitch,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontFamily: AppFonts.family,
                      fontFamilyFallback: AppFonts.fallback,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: 'AppSign（64 位十六进制）',
                      hintStyle: TextStyle(
                        color: Color(0x66FFFFFF),
                        fontSize: 12,
                        fontFamily: AppFonts.family,
                        fontFamilyFallback: AppFonts.fallback,
                      ),
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ],
              if (widget.statusText.isNotEmpty) ...<Widget>[
                const SizedBox(height: 7),
                Row(
                  children: <Widget>[
                    Icon(
                      widget.statusPhase == 'failed'
                          ? CupertinoIcons.exclamationmark_circle_fill
                          : (widget.statusPhase == 'done'
                              ? CupertinoIcons.checkmark_circle_fill
                              : CupertinoIcons.clock),
                      color: widget.statusPhase == 'failed'
                          ? const Color(0xFFFF3B30)
                          : (widget.statusPhase == 'done'
                              ? const Color(0xFF34C759)
                              : const Color(0xFF0A84FF)),
                      size: 13,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        widget.statusText,
                        maxLines: 2,
                        style: TextStyle(
                          color: widget.statusPhase == 'failed'
                              ? const Color(0xFFFF3B30)
                              : const Color(0xFFB0B0B5),
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
